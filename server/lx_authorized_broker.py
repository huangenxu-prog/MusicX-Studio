"""Request bridge for locally approved, authorized JSON metadata endpoints."""
import json
import sys
from pathlib import Path
from .lx_network_policy import Endpoint
from .lx_request_adapter import request_lx

def main():
    policy=json.loads(Path(sys.argv[1]).read_text())
    endpoints=[Endpoint(x["host"],x["path"],tuple(x.get("methods",["GET"]))) for x in policy["endpoints"]]
    opts=json.load(sys.stdin)
    result=request_lx(opts,endpoints=endpoints)
    print(json.dumps(result,ensure_ascii=False))

if __name__=="__main__":
    try:
        main()
    except Exception:
        sys.exit(1)
