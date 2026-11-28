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
    return None

def client_track(platform, original, title, artist, album="", album_id="", duration=0,
                 song_number=0, media_mid="", album_mid="", track_hash=""):
    """Preserve actual platform metadata; never fabricate a missing ID or hash."""
    import math
    if platform not in ("tx","kw","kg") or not title.strip():
        return None
    item = dict(source=platform,sourceID=original,title=title[:512],artist=artist[:512],
                album=album[:512],albumID=album_id[:128],
                duration=duration if math.isfinite(duration) and duration >= 0 else 0)
    if platform=="tx":
        if song_number>0: item["songId"]=song_number
        if media_mid: item["strMediaMid"]=media_mid[:128]
        if album_mid: item["albumMid"]=album_mid[:128]
    elif platform=="kg" and track_hash:
        item["hash"]=track_hash[:128]
    return item
