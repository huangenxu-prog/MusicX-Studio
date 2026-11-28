"""Direct URL API adapter to the existing isolated LX worker."""
import os
from .engine_contract import Result, Status, valid_result
from .lx_ipc import resolve_local

QUALITIES=("128k","320k","flac","flac24bit")

def resolve_configured_track(platform,original,quality,item=None):
    # The standard-quality path is the one covered by the live acceptance.
    # Leave higher qualities to the existing client providers until verified.
    if platform not in ("tx","kw","kg") or quality!="128k" or os.environ.get("STUDIO_LX_PLAYBACK")!="1":
        return Result(Status.NO_MATCH)
    path=os.environ.get("STUDIO_LX_SOCKET","/run/musicxstudio-lx/resolve.sock")
    if not isinstance(item,dict) or item.get("source")!=platform or str(item.get("sourceID"))!=original:
        return Result(Status.NO_MATCH)
    # Only the API's own catalog row crosses the private IPC boundary.
    fields=("source","sourceID","title","artist","album","duration","albumID","albumId","qualitys","qualities","types",
            "hash","fileHash","songId","songid","song_id","strMediaMid","mediaMid","media_mid","albumMid","albummid")
    metadata={k:item[k] for k in fields if k in item}
    reply=resolve_local(original,metadata,path=path,platform=platform,quality=quality)
    if not reply:return Result(Status.NO_MATCH)
    if reply.get("quality")!=quality:return Result(Status.NO_MATCH)
    result=Result(Status.OK,reply.get("url"),quality,reply.get("expires_in",0))
    return result if valid_result(result) else Result(Status.ERROR)


def lookup_track(platform, original, title="", artist=""):
    """Fetch exact track metadata independently of the home catalog."""
    from . import providers as p
    if platform == "wy":
        rows = p.request(p.WY+"song/detail",ids="["+original+"]").get("songs",[])
        row = next((r for r in rows if str(r.get("id"))==original),None)
        return p.wy_song(row) if row else None
    if platform == "tx":
        data = p.qq_catalog("music.pf_song_detail_svr","get_song_detail_yqq",{"song_mid":original})
        row = data.get("track_info") or {}
        if str(row.get("mid") or row.get("songmid")) != original:
            return None
        album = row.get("album") or {}
        file = row.get("file") or {}
        return p.entity("tx","song",original,row.get("title") or row.get("name"),
                        p.names(row.get("singer") or []),album=album.get("name"),
                        albumID=album.get("mid"),duration=row.get("interval"),
                        songId=row.get("id") or row.get("songid"),
                        strMediaMid=file.get("media_mid") or row.get("strMediaMid"))
    if platform == "kg":
        keyword = " ".join(x.strip()[:160] for x in (title,artist) if x.strip())
        if not keyword:
            return None
        data = p.request("https://songsearch.kugou.com/song_search_v2",keyword=keyword,page=1,
                         pagesize=30,userid=0,clientver="",platform="WebFilter")
        if data.get("error_code") != 0:
            return None
        rows = (data.get("data") or {}).get("lists") or []
        row = next((r for r in rows if str(r.get("Audioid"))==original),None)
        if not row or not row.get("FileHash"):
            return None
        return p.entity("kg","song",original,row.get("OriSongName") or row.get("SongName"),
                        p.names(row.get("Singers") or []) or row.get("SingerName"),album=row.get("AlbumName"),
                        albumID=row.get("AlbumID"),duration=row.get("Duration"),hash=row["FileHash"])
    return None


def client_track(platform, original, title, artist, album="", album_id="", duration=0):
    """Adapt the client's existing song metadata to the upstream LX input mapper.
    No new media supplier, no alternate track, no external lookup.
    """
    import math
    if platform != "kw" or not title.strip():
        return None
    return dict(source=platform,sourceID=original,title=title[:512],artist=artist[:512],
                album=album[:512],albumID=album_id[:128],
                duration=duration if math.isfinite(duration) and duration >= 0 else 0)
