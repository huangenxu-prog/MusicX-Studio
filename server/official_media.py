"""Official cover and lyric API; uses the private metadata socket only."""
import math
import re
import threading
import time
from collections import OrderedDict
from typing import Literal
from urllib.parse import urlsplit
from fastapi import APIRouter, HTTPException, Query
from . import official_metadata as official

router = APIRouter()
CACHE = OrderedDict()
LOCK = threading.Lock()
ADMISSION = threading.BoundedSemaphore(3)
MAX_CACHE = 256
TTL = 3600

def identity(value, required=False):
    if not value and not required:return ""
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,128}",value):
        raise HTTPException(422,"无效平台标识")
    return value

def track(source, track_id, title, artist, album, album_id, album_mid, song_id, media_mid, track_hash, duration):
    if not title.strip() or not math.isfinite(duration) or not 0<=duration<=86400:
        raise HTTPException(422,"无效歌曲信息")
    track_id=identity(track_id,True)
    meta=dict(source=source,musicId=track_id,albumName=album,qualitys={},createTime=0,posTime=0,updateTime=0)
    for field,value in (("albumId",album_id),("albumMid",album_mid),("strMediaMid",media_mid),("hash",track_hash)):
        if value:meta[field]=identity(value)
    if song_id:meta["songId"]=song_id
    seconds=int(duration)
    return dict(id=source+"_"+track_id,isLocal=False,name=title,singer=artist,
                interval=f"{seconds//60:02d}:{seconds%60:02d}" if seconds else None,meta=meta)

def media_result(operation,source,info):
    key=(operation,source,info["meta"]["musicId"],tuple(sorted((k,str(v)) for k,v in info["meta"].items())),info["name"],info["singer"],info["interval"])
    now=time.monotonic()
    with LOCK:
        cached=CACHE.get(key)
        if cached and now-cached[0]<TTL:
            CACHE.move_to_end(key)
            return cached[1]
    if not ADMISSION.acquire(blocking=False):
        raise HTTPException(503,"内容服务繁忙",headers={"Retry-After":"2"})
    try:
        raw=official.request("getMusicPic" if operation=="artwork" else "getMusicLyric",source,musicInfo=info)
        if operation=="artwork":
            url=raw if isinstance(raw,str) else raw.get("url")
            parsed=urlsplit(url) if isinstance(url,str) else None
            if not parsed or parsed.scheme not in ("http","https") or not parsed.hostname or parsed.username or parsed.password or len(url)>4096:
                raise ValueError("invalid artwork")
            result={"url":url}
        else:
            data=raw.get("info",raw)
            lyric=data.get("lyric")
            translated=data.get("tlyric")
            if not isinstance(lyric,str) or not lyric.strip() or len(lyric)>250000:
                raise ValueError("missing lyric")
            result={"lyric":lyric,"tlyric":translated if isinstance(translated,str) and len(translated)<=250000 else None}
        with LOCK:
            CACHE[key]=(time.monotonic(),result)
            CACHE.move_to_end(key)
            while len(CACHE)>MAX_CACHE:CACHE.popitem(last=False)
        return result
    except (OSError,ValueError,TypeError,KeyError,AttributeError):
        raise HTTPException(503,"歌曲元数据暂不可用",headers={"Retry-After":"5"}) from None
    finally:
        ADMISSION.release()

@router.get("/api/v1/metadata/{operation}/{platform}/{track_id}")
def metadata(operation:Literal["artwork","lyrics"],platform:Literal["wy","tx","kg","kw"],track_id:str,
             title:str=Query(...,max_length=512),artist:str=Query("",max_length=512),
             album:str=Query("",max_length=512),album_id:str=Query("",max_length=128),
             album_mid:str=Query("",max_length=128),song_id:int=Query(0,ge=0,le=9223372036854775807),
             media_mid:str=Query("",max_length=128),track_hash:str=Query("",max_length=128),
             duration:float=Query(0,ge=0,le=86400)):
    info=track(platform,track_id,title,artist,album,album_id,album_mid,song_id,media_mid,track_hash,duration)
    return media_result(operation,platform,info)
