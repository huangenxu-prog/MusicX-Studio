"""Shared URL-only engine contract. No audio transfer, no script execution."""
from dataclasses import dataclass
from enum import Enum
from typing import Optional, Protocol
from urllib.parse import urlsplit
import re
import ipaddress
import time
from collections import deque
from threading import Lock

class Status(str, Enum):
    OK = "ok"
    NO_MATCH = "no_match"
    DENIED = "denied"
    TIMEOUT = "timeout"
    ERROR = "error"
    DISABLED = "disabled"

@dataclass(frozen=True)
class Track:
    platform: str
    source_id: str
    title: str = ""
    artist: str = ""
    quality: str = "128k"

@dataclass(frozen=True)
class Result:
    status: Status
    url: Optional[str] = None
    quality: Optional[str] = None
    expires_in: int = 0

class Engine(Protocol):
    name: str
    def resolve(self, track: Track) -> Result: ...

def valid_result(result):
    if not isinstance(result.status, Status):
        return False
    if result.status != Status.OK:
        return result.url is None
    if not isinstance(result.url, str) or len(result.url)>4096 or any(c.isspace() for c in result.url):
        return False
    try:
        u = urlsplit(result.url)
        host = u.hostname or ""
        try:
            ipaddress.ip_address(host)
            return False
        except ValueError:
            pass
        if "." not in host or host.endswith((".local", ".localhost", ".internal", ".test")):
            return False
        return (u.scheme in ("http","https") and bool(u.hostname) and not u.username and
                not u.password and u.port in (None,80 if u.scheme == "http" else 443) and not u.fragment and
                result.quality in ("128k","320k","flac","flac24bit") and
                0 <= result.expires_in <= 300)
    except ValueError:
        return False

class Dispatcher:
    """Ordered engine registry with bounded, URL-free in-memory reporting.
    Only trusted adapters may be registered. Adapters enforce authorization,
    outbound policy, hard deadlines and direct-CDN eligibility themselves.
    """
    def __init__(self, engines=()):
        self.engines = tuple(engines)
        names = [e.name for e in self.engines]
        if len(names)!=len(set(names)) or any(not re.fullmatch(r"[a-z0-9_-]{1,64}",n) for n in names):
            raise ValueError("invalid engine registry")
        self.events = deque(maxlen=2048)
        self.lock = Lock()

    def resolve(self, track):
        for engine in self.engines:
            started=time.monotonic()
            try:
                result=engine.resolve(track)
                if (not isinstance(result,Result) or not valid_result(result) or
                    (result.status == Status.OK and result.quality != track.quality)):
                    result=Result(Status.ERROR)
            except TimeoutError:
                result=Result(Status.TIMEOUT)
            except Exception:
                result=Result(Status.ERROR)
            with self.lock:
                self.events.append((engine.name,track.platform,result.status.value,
                                    round((time.monotonic()-started)*1000)))
            if result.status==Status.OK and result.quality==track.quality:
                return result
            # An explicit entitlement denial is terminal, not an unlock trigger.
            if result.status==Status.DENIED:
                return result
        return Result(Status.NO_MATCH)

    def report(self):
        with self.lock:
            rows=list(self.events)
        summary={}
        for engine,platform,status,ms in rows:
            key=(engine,platform)
            item=summary.setdefault(key,{"engine":engine,"platform":platform,"attempts":0,"statuses":{},"total_ms":0})
            item["attempts"]+=1
            item["statuses"][status]=item["statuses"].get(status,0)+1
            item["total_ms"]+=ms
        for item in summary.values():
            item["average_ms"]=round(item.pop("total_ms")/item["attempts"],1)
        return list(summary.values())
