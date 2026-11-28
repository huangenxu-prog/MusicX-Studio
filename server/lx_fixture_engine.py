"""Offline subprocess contract test. Never execute user scripts or access network."""
import json
import os
import subprocess
from pathlib import Path
from .engine_contract import Track, Result, Status

class OfflineLXEngine:
    name = "lx-fixture"
    def __init__(self, runner, bundle, node="node", timeout=2):
        self.runner = str(Path(runner).resolve())
        self.bundle = str(Path(bundle).resolve())
        self.node = node
        self.timeout = timeout

    def resolve(self, track: Track):
        request = json.dumps({"platform":track.platform,"source_id":track.source_id,"quality":track.quality})
        try:
            proc = subprocess.run([self.node,self.runner,self.bundle], input=request, text=True,
                capture_output=True, timeout=self.timeout, check=False,
                env={"PATH":os.defpath,"LANG":"C.UTF-8"})
        except subprocess.TimeoutExpired:
            return Result(Status.TIMEOUT)
        except OSError:
            return Result(Status.ERROR)
        if proc.returncode or len(proc.stdout)>4096:
            return Result(Status.ERROR)
        try:
            obj=json.loads(proc.stdout)
            # This experimental adapter cannot return live URLs.
            if obj.get("status") == "no_match":
                return Result(Status.NO_MATCH)
            if obj.get("url") != "https://audio.example.invalid/fixture.mp3":
                return Result(Status.ERROR)
            if obj.get("quality") != track.quality:
                return Result(Status.ERROR)
            return Result(Status.OK,obj["url"],obj["quality"],30)
        except (ValueError,TypeError,AttributeError):
            return Result(Status.ERROR)
