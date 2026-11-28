"""Request bridge for locally approved, authorized JSON metadata endpoints."""
import json
import sys
from pathlib import Path
from .lx_network_policy import Endpoint
from .lx_metadata_transport import request_metadata

def main():
    policy=json.loads(Path(sys.argv[1]).read_text())
    endpoints=[Endpoint(x["host"],x["path"],tuple(x.get("methods",["GET"]))) for x in policy["endpoints"]]
    opts=json.load(sys.stdin)
    method=str(opts.get("method") or "GET").upper()
    payload=opts.get("body")
    if isinstance(payload,str):
        payload=json.loads(payload)
    result=request_metadata(opts["url"],method,endpoints,payload=payload)
    print(json.dumps(result,ensure_ascii=False))

if __name__=="__main__":
    try:
        main()
    except Exception:
        sys.exit(1)
