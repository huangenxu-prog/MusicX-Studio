"""Offline integration seam: preserve primary replies, gate optional Coda fallback.

Not connected to production routes. Only a trusted primary adapter can assert
that no provider request was sent. Never derive that fact from a legacy 404,
None, generic exception, malformed reply, or client-supplied metadata.
"""
from dataclasses import dataclass
from enum import Enum
import logging
import re
from .engine_contract import Result, Status, valid_result

LOG = logging.getLogger(__name__)


class PrimaryState(Enum):
    SUCCESS = "success"
    DENIED = "denied"
    UNKNOWN = "unknown"
    PRE_REQUEST_OUTAGE = "pre_request_outage"


@dataclass(frozen=True)
class PrimaryOutcome:
    state: PrimaryState
    reply: object = None


@dataclass(frozen=True)
class Selection:
    primary: PrimaryOutcome
    fallback: Result = None


def select_playback(track, primary, secondary, *, enabled=False, authorize=None):
    """Only opt in with fresh independent server-side authorization.

    Primary reply is opaque and never rewritten. Authorization must come from
    a trusted provider entitlement adapter, not metadata inference or a client
    flag. No such adapter is wired in the current legacy production API.
    """
    if not enabled or primary.state is not PrimaryState.PRE_REQUEST_OUTAGE:
        return Selection(primary)
    pattern = {"wy": r"[1-9][0-9]{0,18}", "tx": r"[A-Za-z0-9]{1,64}"}.get(track.platform)
    if (not pattern or track.quality != "128k"
            or not isinstance(track.source_id, str)
            or not re.fullmatch(pattern, track.source_id) or authorize is None):
        return Selection(primary)
    try:
        if authorize(track) is not True:
            return Selection(primary)
        result = secondary.resolve(track)
        if (not isinstance(result, Result) or result.status is not Status.OK
                or result.quality != track.quality or type(result.expires_in) is not int
                or not valid_result(result)):
            LOG.warning("coda_dispatch outcome=backup_unavailable")
            return Selection(primary)
        return Selection(primary, result)
    except Exception:
        LOG.warning("coda_dispatch outcome=backup_error")
        return Selection(primary)


def fallback_payload(track, selection):
    """Serialize only the validated backup response, not a legacy primary."""
    result = selection.fallback
    if result is None:
        return None
    payload = dict(url=result.url, track_id=track.source_id,
                   resolved_source=track.platform, quality=result.quality,
                   expires_in=result.expires_in, provider="studio-coda")
    if track.platform == "wy":
        payload["bitrate"] = 128000
    return payload
