"""Unified URL-only playback registry for reviewed, explicitly authorized providers.

The existing NetEase service remains unchanged. Other platforms are opt-in
through a local operator-owned manifest; imported community scripts are never
automatically granted network access or playback permission.
"""
import json
import os
from pathlib import Path
from threading import BoundedSemaphore

from .engine_contract import Dispatcher, Track, Result, Status
from .lx_approved_engine import ApprovedLXEngine

QUALITIES = ("128k","320k","flac","flac24bit")
PLATFORMS = ("tx","kw","kg")
slots = BoundedSemaphore(2)

def resolve_approved_track(platform, original, quality):
    if platform not in PLATFORMS or quality not in QUALITIES:
        return Result(Status.NO_MATCH)
    manifest = os.environ.get("STUDIO_APPROVED_LX_MANIFEST")
    if not manifest:
        return Result(Status.NO_MATCH)
    if not slots.acquire(blocking=False):
        return Result(Status.TIMEOUT)
    try:
        cfg = json.loads(Path(manifest).read_text(encoding="utf-8"))
        entries = cfg["providers"]
        if not isinstance(entries,list) or len(entries)>3:
            return Result(Status.ERROR)
        engines = [
            ApprovedLXEngine(row["name"],cfg["runner"],cfg["bundle"],row["script"],row["policy"])
            for row in entries
        ]
        return Dispatcher(engines).resolve(Track(platform,original,quality=quality))
    except (OSError,ValueError,TypeError,KeyError,AttributeError):
        return Result(Status.ERROR)
    finally:
        slots.release()
