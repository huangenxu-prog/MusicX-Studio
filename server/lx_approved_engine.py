"""Invoke an explicitly authorized LX provider through the URL-only engine contract."""
import hashlib
import json
import os
import shutil
import subprocess
from pathlib import Path
from urllib.parse import urlsplit
from .engine_contract import Result, Status, valid_result

class ApprovedLXEngine:
    def __init__(self, name, runner, bundle, script, policy, *, node="node", timeout=12):
        self.name=name
        self.runner=Path(runner).resolve()
        self.bundle=Path(bundle).resolve()
        self.script=Path(script).resolve()
        self.policy=Path(policy).resolve()
        self.node=shutil.which(node) or node
        self.timeout=timeout

    def resolve(self, track):
        try:
            policy=json.loads(self.policy.read_text())
            if hashlib.sha256(self.script.read_bytes()).hexdigest()!=policy["script_sha256"]:
                return Result(Status.DISABLED)
            if track.platform not in policy["platforms"]:
                return Result(Status.NO_MATCH)
            # The provider grant is local operator configuration, not client input.
            grant=policy["tracks"].get(track.platform+":"+track.source_id)
            if not grant or track.quality not in grant["qualities"]:
                return Result(Status.NO_MATCH)
            music_info=grant["music_info"]
            request=json.dumps({"source":track.platform,"quality":track.quality,"musicInfo":music_info})
            proc=subprocess.run([self.node,str(self.runner),str(self.bundle),str(self.script),str(self.policy)],
                input=request,text=True,capture_output=True,timeout=self.timeout,check=False,
                cwd=str(self.runner.parent.parent),env={"PATH":os.defpath,"LANG":"C.UTF-8"})
            if proc.returncode or len(proc.stdout)>8192:
                return Result(Status.ERROR)
            result=json.loads(proc.stdout)
            if result.get("status")=="no_match":
                return Result(Status.NO_MATCH)
            if result.get("status")!="candidate" or result.get("quality")!=track.quality:
                return Result(Status.ERROR)
            url=result.get("url")
            if not isinstance(url,str) or urlsplit(url).hostname not in policy["audio_hosts"]:
                return Result(Status.ERROR)
            final=Result(Status.OK,url,track.quality,30)
            return final if valid_result(final) else Result(Status.ERROR)
        except subprocess.TimeoutExpired:
            return Result(Status.TIMEOUT)
        except (OSError,ValueError,KeyError,TypeError,AttributeError):
            return Result(Status.ERROR)
