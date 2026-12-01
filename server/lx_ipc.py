"""Playback IPC and catalog metadata formatting; no runtime or database access."""
import json
import socket
import errno
import logging
from threading import BoundedSemaphore
from time import monotonic

# Keep waiting playback requests below the shared API thread-pool budget.
_SLOTS = BoundedSemaphore(8)
_TIMEOUT = 15.0
_LOG = logging.getLogger("uvicorn.error")

def track_info(track_id,item):
    from .lx_catalog_metadata import to_anylisten, to_lx
    info = to_lx(to_anylisten("wy",track_id,item))
    # Preserve the deployed worker's legacy duration and identity aliases.
    info.update(id=track_id,musicId=track_id,interval=int(item.get("duration") or 0),
                hash=item.get("hash") or track_id,albumId=item.get("albumID") or "")
    return info

def resolve_local(song_id, info=None, path="/run/musicxstudio-lx/resolve.sock", *, platform="wy", quality="128k"):
    """A null reply means no match; transport failure is a transient 503 at the API."""
    started=monotonic()
    status="error"
    phase="admission"
    observation="unknown"
    acquired=_SLOTS.acquire(blocking=False)
    try:
        if not acquired:
            status="busy"
            observation="local_busy"
            raise TimeoutError("playback resolver busy")
        phase="prepare"
        deadline=started+_TIMEOUT
        def remaining(sock):
            seconds=deadline-monotonic()
            if seconds<=0:raise TimeoutError("playback IPC deadline")
            sock.settimeout(seconds)
        payload={"track_id":song_id,"platform":platform,"quality":quality}
        if info is not None:
            from .lx_catalog_metadata import to_anylisten
            payload["music_info"]=to_anylisten(platform,song_id,info)
        raw=json.dumps(payload,ensure_ascii=False).encode()+b"\n"
        if len(raw)>8192:raise ValueError("playback request too large")
        phase="socket_open"
        with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as s:
            remaining(s)
            phase="connect"
            try:
                s.connect(path)
            except OSError as exc:
                # One IPC invocation only: not proof of chain-wide outage,
                # provider entitlement or absence of earlier requests.
                if exc.errno in (errno.ENOENT, errno.ECONNREFUSED):
                    observation="local_connect_unavailable"
                raise
            phase="send"
            remaining(s)
            s.sendall(raw)
            phase="receive"
            reply=bytearray()
            while b"\n" not in reply:
                remaining(s)
                block=s.recv(min(4096,8193-len(reply)))
                if not block:raise ConnectionError("playback IPC closed before reply")
                reply.extend(block)
                if len(reply)>8192:raise ValueError("playback reply too large")
            phase="decode"
            result=json.loads(reply.split(b"\n",1)[0])
        if result is None:
            status="no_match"
            phase="complete"
            observation="null_reply"
            return None
        phase="identity"
        if not isinstance(result,dict) or result.get("track_id")!=song_id or result.get("resolved_source")!=platform:
            raise ValueError("playback reply identity mismatch")
        status="ok"
        phase="complete"
        observation="matched_reply"
        return result
    except TimeoutError:
        if status!="busy":status="timeout"
        raise
    finally:
        if acquired:_SLOTS.release()
        _LOG.info("PLAYBACK_IPC platform=%s quality=%s status=%s elapsed_ms=%d phase=%s observation=%s",
                  platform,quality,status,round((monotonic()-started)*1000),phase,observation)
