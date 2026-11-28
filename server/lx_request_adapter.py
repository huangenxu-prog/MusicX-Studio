"""Generic LX request adapter for operator-authorized metadata providers.

Accept the upstream preload's options without per-provider rewrites.
Only bounded public HTTPS metadata responses are consumed.
"""
import json
import http.client
import socket
from urllib.parse import urlsplit, urlencode, urljoin
from .lx_metadata_transport import PinnedHTTPS
from .lx_network_policy import public_addresses, MAX_RESPONSE_BYTES
from .lx_metadata_response import RejectedResponse

class PinnedHTTP(http.client.HTTPConnection):
    def __init__(self, host, address, timeout):
        super().__init__(host,80,timeout=timeout)
        self.address=address

    def connect(self):
        self.sock=socket.create_connection((self.address,80),self.timeout)

def request_lx(opts, *, endpoints=None, resolve=socket.getaddrinfo, connection=PinnedHTTPS, allow_http=False, timeout_cap=5, redirect_budget=0, upstream_defaults=False):
    from .lx_network_policy import authorize
    url=opts["url"]
    method=str(opts.get("method") or "GET").upper()
    if not isinstance(url,str) or len(url)>8192 or any(ord(c)<=32 or ord(c)==127 for c in url) or "\\" in url:
        raise RejectedResponse("invalid URL")
    u=urlsplit(url)
    plain=u.scheme=="http" and allow_http and endpoints is None and method in ("GET","HEAD")
    port=80 if plain else 443
    if (u.scheme!="https" and not plain) or not u.hostname or u.username is not None or u.password is not None or u.port not in (None,port) or u.fragment or method not in ("GET","POST","HEAD"):
        raise RejectedResponse("unsupported request")
    if endpoints is not None and not authorize(url,method,endpoints):
        raise RejectedResponse("endpoint not approved")
    addresses=list(dict.fromkeys(r[4][0] for r in resolve(u.hostname,port,type=socket.SOCK_STREAM)))
    if not public_addresses(addresses):
        raise RejectedResponse("address not public")
    headers={}
    blocked={"host","connection","content-length","transfer-encoding","upgrade","proxy-authorization","proxy-connection","accept-encoding","range","te","trailer","expect"}
    for k,v in (opts.get("headers") or {}).items():
        k=str(k).lower()
        if k not in blocked and isinstance(v,(str,int,float)):
            headers[k]=str(v)
    if plain and any(k in headers for k in ("authorization","cookie","x-api-key","api-key")):
        raise RejectedResponse("plaintext credential header")
    headers["accept-encoding"]="identity"
    headers.setdefault("user-agent", "Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/69.0.3497.100 Safari/537.36" if upstream_defaults else "MusicX-Studio")
    body=None
    if opts.get("binary") is not None or opts.get("formdata") is not None:
        raise RejectedResponse("binary or multipart not supported")
    if opts.get("json") is not None:
        body=json.dumps(opts["json"],ensure_ascii=False,separators=(",",":")).encode()
        headers.setdefault("content-type","application/json")
    elif opts.get("form") is not None:
        body=urlencode(opts["form"],doseq=True).encode()
        headers.setdefault("content-type","application/x-www-form-urlencoded")
    elif opts.get("text") is not None:
        body=str(opts["text"]).encode()
        if upstream_defaults:headers.setdefault("content-type","text/plain")
    elif isinstance(opts.get("body"),str):
        body=opts["body"].encode("utf-8")
    elif opts.get("body") is not None:
        body=json.dumps(opts["body"],ensure_ascii=False).encode()
        headers.setdefault("content-type","application/json")
    if body is not None and (method!="POST" or len(body)>65536):
        raise RejectedResponse("invalid request body")
    timeout=min(timeout_cap,max(1,float(opts.get("timeout") or timeout_cap*1000)/1000))
    conn=(PinnedHTTP if plain else connection)(u.hostname,addresses[0],timeout)
    try:
        conn.request(method,(u.path or "/")+("?" + u.query if u.query else ""),body=body,headers=headers)
        response=conn.getresponse()
        try:
            result={"statusCode":response.status,"statusMessage":http.client.responses.get(response.status,""),"headers":{k.lower():v for k,v in response.headers.items()},"body":None}
            if response.status in (301,302,303,307,308) and redirect_budget>0 and response.headers.get("Location"):
                target=urljoin(url,response.headers["Location"])
                dest=urlsplit(target)
                # Redirects are revalidated; only metadata requests, never media transfer.
                if (dest.scheme,dest.hostname,dest.port)!=(u.scheme,u.hostname,u.port):
                    if any(k in headers for k in ("authorization","cookie","x-api-key","api-key")) or method=="POST":
                        raise RejectedResponse("cross-origin credential redirect")
                follow={**opts,"url":target}
                if method!="HEAD" and (response.status==303 or (response.status in (301,302) and method=="POST")):
                    follow["method"]="GET"
                    for key in ("json","form","text","body","binary","formdata"):follow.pop(key,None)
                    follow["headers"]={k:v for k,v in (opts.get("headers") or {}).items() if k.lower() not in ("content-type","content-length")}
                response.close()
                conn.close()
                return request_lx(follow,endpoints=endpoints,resolve=resolve,connection=connection,allow_http=allow_http,timeout_cap=timeout_cap,redirect_budget=redirect_budget-1,upstream_defaults=upstream_defaults)
            if method=="HEAD" or response.status in (204,304) or 300<=response.status<400:
                return result
            mime=response.headers.get("Content-Type","").split(";",1)[0].strip().lower()
            if mime not in ("application/json","text/plain","text/html","text/json") and not (mime.startswith("application/") and mime.endswith("+json")):
                raise RejectedResponse("non-metadata response")
            if response.headers.get("Content-Encoding","identity").lower()!="identity":
                raise RejectedResponse("unsupported encoding")
            length=response.headers.get("Content-Length")
            if length is not None and not 0<=int(length)<=MAX_RESPONSE_BYTES:
                raise RejectedResponse("response too large")
            raw=response.read(MAX_RESPONSE_BYTES+1)
            if len(raw)>MAX_RESPONSE_BYTES:
                raise RejectedResponse("response too large")
            if length is not None and len(raw)!=int(length):
                raise RejectedResponse("response length mismatch")
            value=raw.decode("utf-8-sig")
            try:
                result["body"]=json.loads(value)
            except ValueError:
                result["body"]=value
            return result
        finally:
            response.close()
    finally:
        conn.close()
