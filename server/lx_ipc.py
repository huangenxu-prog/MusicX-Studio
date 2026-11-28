"""Playback IPC and catalog metadata formatting; no runtime or database access."""
import json
import socket

def track_info(track_id,item):
    return {"songmid":track_id,"id":track_id,"musicId":track_id,
            "name":item.get("title") or "", "singer":item.get("artist") or "",
            "albumName":item.get("album") or "", "interval":int(item.get("duration") or 0),
            "hash":item.get("hash") or track_id,"albumId":item.get("albumID") or ""}

def resolve_local(song_id, info=None, path="/run/musicxstudio-lx/resolve.sock"):
    try:
        payload={"track_id":song_id}
        if info is not None:payload["music_info"]=info
        raw=json.dumps(payload,ensure_ascii=False).encode()+b"\n"
        if len(raw)>8192:return None
        with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as s:
            s.settimeout(19)
            s.connect(path)
            s.sendall(raw)
            with s.makefile("rb") as f:
                result=json.loads(f.readline(8193))
            return result if isinstance(result,dict) and result.get("track_id")==song_id else None
    except (OSError,ValueError,TypeError):return None
