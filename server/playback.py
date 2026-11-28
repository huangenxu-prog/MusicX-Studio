"""Bounded server-side playback URL resolution for platform-authorized public tracks."""
from collections import OrderedDict
from threading import Lock, BoundedSemaphore
from time import monotonic
from urllib.parse import urlsplit, urlunsplit
from urllib.request import Request, build_opener, HTTPRedirectHandler
from .playback_probe import native_request

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None

def authorized_url(data, song_id):
    if not isinstance(data, dict) or data.get("code") != 200:
        return None
    for row in data.get("data") or []:
        if str(row.get("id")) != song_id or row.get("code") != 200:
            continue
        # Only the observed public standard-quality case; do not unlock paid tracks.
        if row.get("fee") not in (0, 8) or row.get("freeTrialInfo") is not None:
            continue
        if not row.get("size") or not row.get("time") or not row.get("br"):
            continue
        raw = row.get("url")
        if not isinstance(raw, str):
            continue
        u = urlsplit(raw)
        if u.scheme not in ("http", "https") or not u.hostname or u.username or u.password or u.port not in (None, 443):
            continue
        if not u.hostname.endswith((".music.126.net", ".music.163.com")):
            continue
        ttl = min(60, max(0, int(row.get("expi") or 0) - 15))
        if ttl <= 0:
            continue
        return {"url":urlunsplit(("https",u.netloc,u.path,u.query,"")), "resolved_source":"wy",
                "track_id":song_id,"provider":"studio-netease-native","bitrate":row["br"],"expires_in":ttl}
    return None

def verify_https(result):
    req = Request(result["url"], method="HEAD", headers={"User-Agent":"Mozilla/5.0"})
    with build_opener(NoRedirect()).open(req, timeout=3) as response:
        return response.status == 200 and response.headers.get_content_type().startswith("audio/")

class Resolver:
    def __init__(self, request=native_request, verify=verify_https, clock=monotonic):
        self.request, self.verify, self.clock = request, verify, clock
        self.cache = OrderedDict()
        self.lock = Lock()
        self.slots = BoundedSemaphore(4)

    def resolve(self, song_id):
        with self.lock:
            entry = self.cache.get(song_id)
            if entry and entry[0] > self.clock():
                self.cache.move_to_end(song_id)
                return dict(entry[1], expires_in=max(1,int(entry[0]-self.clock()))) if entry[1] else None
        if not self.slots.acquire(blocking=False):
            raise TimeoutError("resolver busy")
        try:
            result = authorized_url(self.request(song_id), song_id)
            if result and not self.verify(result):
                return None
            ttl = result["expires_in"] if result else 15
            with self.lock:
                self.cache[song_id] = (self.clock()+ttl,result)
                self.cache.move_to_end(song_id)
                while len(self.cache)>512:
                    self.cache.popitem(last=False)
            return result
        finally:
            self.slots.release()

resolver = Resolver()
