"""Native resolver adapter. Existing public endpoint stays unchanged."""
import re
from .engine_contract import Result, Status
from .playback import resolver

class NativeEngine:
    name = "native"
    def __init__(self, backend=resolver):
        self.backend = backend

    def resolve(self, track):
        if track.platform != "wy" or track.quality != "128k":
            return Result(Status.NO_MATCH)
        if not re.fullmatch(r"[1-9][0-9]{0,18}", track.source_id):
            return Result(Status.NO_MATCH)
        result = self.backend.resolve(track.source_id)
        if result is None:
            # Legacy resolver does not distinguish denial from a missing URL.
            # Treat unknown authorization conservatively; do not try another
            # engine as an entitlement workaround.
            return Result(Status.DENIED)
        if result.get("track_id") != track.source_id or result.get("resolved_source") != "wy":
            return Result(Status.ERROR)
        if not 120000 <= result.get("bitrate", 0) <= 140000:
            return Result(Status.ERROR)
        return Result(Status.OK,result["url"],"128k",result["expires_in"])
