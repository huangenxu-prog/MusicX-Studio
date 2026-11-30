"""Direct URL API adapter to the existing isolated LX worker."""
import os
import logging
import ipaddress
from urllib.parse import urlsplit

_LOG=logging.getLogger("uvicorn.error")
from .engine_contract import Result, Status, valid_result
from .lx_ipc import resolve_local

QUALITIES=("128k","320k","flac","flac24bit")

def rejection_reasons(result):
    """Report only fixed diagnostic labels, never upstream addresses or tokens."""
    reasons=[]
    raw=result.url
    if not isinstance(raw,str):
        reasons.append("url_type")
    else:
        if len(raw)>4096:reasons.append("url_length")
        if any(ch.isspace() for ch in raw):reasons.append("url_whitespace")
        try:
            u=urlsplit(raw)
            host=u.hostname or ""
            try:ipaddress.ip_address(host)
            except ValueError:pass
            else:reasons.append("ip_host")
            if not host or "." not in host or host.endswith((".local",".localhost",".internal",".test")):reasons.append("host_format")
            if u.scheme not in ("http","https"):reasons.append("scheme")
            if u.username or u.password:reasons.append("userinfo")
            if u.port not in (None,80 if u.scheme=="http" else 443):reasons.append("port")
            if u.fragment:reasons.append("fragment")
        except ValueError:reasons.append("url_parse")
    if result.quality not in QUALITIES:reasons.append("quality")
    if not isinstance(result.expires_in,(int,float)) or not 0<=result.expires_in<=300:reasons.append("expiry")
    return ",".join(reasons) or "unknown"

def resolve_configured_track(platform,original,quality,item=None):
    if platform not in ("tx","kw","kg") or quality not in QUALITIES or os.environ.get("STUDIO_LX_PLAYBACK")!="1":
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
    result=Result(Status.OK,reply.get("url"),reply.get("quality"),reply.get("expires_in",0))
    try:
        accepted=valid_result(result)
    except (TypeError,ValueError):
        _LOG.warning("PLAYBACK_REJECT platform=%s requested=%s reason=%s validator_exception=1",
                     platform,quality,rejection_reasons(result))
        raise
    if not accepted:
        _LOG.warning("PLAYBACK_REJECT platform=%s requested=%s reason=%s actual_quality=%s",
                     platform,quality,rejection_reasons(result),
                     result.quality if result.quality in QUALITIES else "unsupported")
    if accepted:
        return result
    # An otherwise valid direct URL with a public literal IP cannot be
    # consumed by the frozen iOS client. Treat this tier as unavailable,
    # allowing its existing advertised-quality fallback, not an entitlement
    # bypass. All other malformed URLs remain hard failures.
    if platform=="tx" and rejection_reasons(result)=="ip_host":
        try:
            host=urlsplit(result.url).hostname
            address=ipaddress.ip_address(host)
            if address.is_global and not address.is_multicast and not address.is_reserved:
                _LOG.info("PLAYBACK_TIER_UNUSABLE platform=%s requested=%s reason=public_ip_host",
                          platform,quality)
                return Result(Status.NO_MATCH)
        except (ValueError,TypeError):
            pass
    return Result(Status.ERROR)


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
    if platform not in ("wy","tx","kw","kg") or not title.strip():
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
