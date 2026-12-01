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
        if platform!="wy":payload.update(platform=platform,quality=quality)
        if info is not None:payload["music_info"]=info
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

# Experimental typed observation. The legacy resolve_local function above is
# intentionally unchanged; this is not wired to production playback routes.
from dataclasses import dataclass
from enum import Enum
import errno
from time import monotonic


class IPCState(Enum):
    MATCHED_REPLY = "matched_reply"
    CONNECT_UNAVAILABLE = "connect_unavailable"
    CONNECT_UNKNOWN = "connect_unknown"
    SEND_UNKNOWN = "send_unknown"
    RECEIVE_UNKNOWN = "receive_unknown"
    INVALID_REPLY = "invalid_reply"
    INVALID_REQUEST = "invalid_request"


@dataclass(frozen=True)
class IPCObservation:
    state: IPCState
    reply: object = None


def observe_local(song_id, info=None, path="/run/musicxstudio-lx/resolve.sock",
                  *, platform="wy", quality="128k", timeout=2.0, connector=socket.socket):
    """Observe one IPC operation; never infer authorization from its result.

    CONNECT_UNAVAILABLE means this invocation did not send bytes to the LX
    worker. It says nothing about earlier attempts or the native resolver.
    All post-connect failures remain ambiguous, including partial writes.
    """
    try:
        payload = {"track_id": song_id}
        if platform != "wy":
            payload.update(platform=platform, quality=quality)
        if info is not None:
            payload["music_info"] = info
        raw = json.dumps(payload, ensure_ascii=False).encode() + b"\n"
        if len(raw) > 8192 or not 0.1 <= timeout <= 19:
            return IPCObservation(IPCState.INVALID_REQUEST)
    except (ValueError, TypeError, UnicodeError):
        return IPCObservation(IPCState.INVALID_REQUEST)
    deadline = monotonic() + timeout
    def remaining():
        left = deadline - monotonic()
        if left <= 0:
            raise TimeoutError()
        return left
    stage = "connect"
    try:
        with connector(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
            conn.settimeout(remaining())
            try:
                conn.connect(path)
            except OSError as error:
                if error.errno in (errno.ENOENT, errno.ECONNREFUSED):
                    return IPCObservation(IPCState.CONNECT_UNAVAILABLE)
                return IPCObservation(IPCState.CONNECT_UNKNOWN)
            stage = "send"
            conn.settimeout(remaining())
            conn.sendall(raw)
            stage = "receive"
            buffer = bytearray()
            while b"\n" not in buffer:
                conn.settimeout(remaining())
                chunk = conn.recv(min(4096, 8193 - len(buffer)))
                if not chunk:
                    return IPCObservation(IPCState.RECEIVE_UNKNOWN)
                buffer.extend(chunk)
                if len(buffer) > 8192:
                    return IPCObservation(IPCState.INVALID_REPLY)
            line, trailing = bytes(buffer).split(b"\n", 1)
            if trailing.strip():
                return IPCObservation(IPCState.INVALID_REPLY)
            try:
                reply = json.loads(line)
            except (ValueError, UnicodeError):
                return IPCObservation(IPCState.INVALID_REPLY)
            if (not isinstance(reply, dict) or reply.get("track_id") != song_id
                    or reply.get("resolved_source") != platform):
                return IPCObservation(IPCState.INVALID_REPLY)
            return IPCObservation(IPCState.MATCHED_REPLY, reply)
    except (OSError, ValueError, TypeError):
        return IPCObservation({"connect": IPCState.CONNECT_UNKNOWN,
                               "send": IPCState.SEND_UNKNOWN,
                               "receive": IPCState.RECEIVE_UNKNOWN}[stage])
