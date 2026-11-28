"""HTTPS transport for explicitly approved metadata endpoints; never fetch audio."""
import http.client
import socket
import ssl
import json
from urllib.parse import urlsplit
from .lx_network_policy import authorize, public_addresses
from .lx_metadata_response import decode_metadata_response, RejectedResponse

class PinnedHTTPS(http.client.HTTPSConnection):
    def __init__(self, host, address, timeout):
        super().__init__(host, 443, timeout=timeout, context=ssl.create_default_context())
        self.address=address
    def connect(self):
        raw=socket.create_connection((self.address,443),self.timeout)
        try:
            self.sock=self._context.wrap_socket(raw,server_hostname=self.host)
        except BaseException:
            raw.close()
            raise

def request_metadata(url, method, endpoints, *, payload=None, timeout=5,
                     resolve=socket.getaddrinfo, connection=PinnedHTTPS):
    if not authorize(url,method,endpoints):
        raise RejectedResponse("endpoint not approved")
    u=urlsplit(url)
    addresses=list(dict.fromkeys(r[4][0] for r in resolve(u.hostname,443,type=socket.SOCK_STREAM)))
    if not public_addresses(addresses):
        raise RejectedResponse("address not public")
    body=None
    headers={"Accept":"application/json","Accept-Encoding":"identity","User-Agent":"MusicX-Studio"}
    if payload is not None:
        if method!="POST":
            raise RejectedResponse("unexpected body")
        body=json.dumps(payload,ensure_ascii=False).encode()
        if len(body)>65536:
            raise RejectedResponse("request too large")
        headers["Content-Type"]="application/json"
    conn=connection(u.hostname,addresses[0],min(5,max(0.1,timeout)))
    try:
        conn.request(method,u.path+("?" + u.query if u.query else ""),body=body,headers=headers)
        response=conn.getresponse()
        try:
            result=decode_metadata_response(method,response)
            result["headers"]={"content-type":response.headers.get("Content-Type","")}
            return result
        finally:
            response.close()
    finally:
        conn.close()
