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
