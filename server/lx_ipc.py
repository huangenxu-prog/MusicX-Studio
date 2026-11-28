"""Playback IPC and catalog metadata formatting; no runtime or database access."""
import json
import socket

def track_info(track_id,item):
    from .lx_catalog_metadata import to_anylisten, to_lx
    info = to_lx(to_anylisten("wy",track_id,item))
    # Preserve the deployed worker's legacy duration and identity aliases.
    info.update(id=track_id,musicId=track_id,interval=int(item.get("duration") or 0),
                hash=item.get("hash") or track_id,albumId=item.get("albumID") or "")
    return info

def resolve_local(song_id, info=None, path="/run/musicxstudio-lx/resolve.sock", *, platform="wy", quality="128k"):
    try:
        payload={"track_id":song_id}
        payload.update(platform=platform,quality=quality)
        if info is not None:
            # Existing catalog-to-Any Listen adapter. The official extension
            # owns conversion from this structure to its LX script parameters.
            from .lx_catalog_metadata import to_anylisten
            payload["music_info"]=to_anylisten(platform,song_id,info)
        raw=json.dumps(payload,ensure_ascii=False).encode()+b"\n"
        if len(raw)>8192:return None
        with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as s:
            s.settimeout(19)
            s.connect(path)
            s.sendall(raw)
            with s.makefile("rb") as f:
                result=json.loads(f.readline(8193))
            return result if isinstance(result,dict) and result.get("track_id")==song_id and result.get("resolved_source")==platform else None
    except (OSError,ValueError,TypeError):return None
