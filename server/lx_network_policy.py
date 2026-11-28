"""Fail-closed policy for a future metadata-only broker.
Pure validation only: no network access and no execution of source scripts.
A separate transport must enforce DNS pinning, TLS, bounded responses and
no redirects before this policy can be used with live endpoints.
"""
from dataclasses import dataclass
import ipaddress
import re
from urllib.parse import urlsplit

MAX_RESPONSE_BYTES = 256 * 1024

@dataclass(frozen=True)
class Endpoint:
    host: str
    path: str
    methods: tuple = ("GET",)
    
    def __post_init__(self):
        if not re.fullmatch(r"[a-z0-9-]+(?:\.[a-z0-9-]+)+", self.host):
            raise ValueError("invalid host")
        if self.host.endswith((".local", ".internal", ".localhost", ".test")):
            raise ValueError("local host")
        try:
            ipaddress.ip_address(self.host)
        except ValueError:
            pass
        else:
            raise ValueError("IP literals forbidden")
        if not self.path.startswith("/") or any(x in self.path for x in ("%", "?", "#", "\\", "..", "//")):
            raise ValueError("invalid path")
        if not self.methods or any(m not in ("GET","HEAD","POST") for m in self.methods):
            raise ValueError("invalid method")

def authorize(url, method, endpoints):
    if not isinstance(url,str) or len(url)>4096 or any(ord(c)<=32 or ord(c)==127 for c in url):
        return False
    if "\\" in url:
        return False
    try:
        u=urlsplit(url)
        if u.scheme!="https" or u.username is not None or u.password is not None or u.port not in (None,443) or u.fragment:
            return False
        return any(u.hostname==e.host and u.path==e.path and method in e.methods for e in endpoints)
    except ValueError:
        return False

def public_addresses(addresses):
    """All resolved addresses must be public. Transport must pin these addresses."""
    if not addresses:
        return False
    try:
        for value in addresses:
            ip=ipaddress.ip_address(value)
            if getattr(ip,"ipv4_mapped",None):
                ip=ip.ipv4_mapped
            if not ip.is_global or ip.is_multicast or ip.is_reserved or ip.is_loopback or ip.is_link_local:
                return False
        return True
    except ValueError:
        return False

def allowed_response(method, status, content_type, length):
    """Header gate only. Unknown length still requires a streaming byte limit."""
    if not 200<=status<300 or status==206:
        return False
    if method=="HEAD":
        return True
    if method not in ("GET","POST"):
        return False
    mime=content_type.split(";",1)[0].strip().lower()
    if mime!="application/json" and not (mime.startswith("application/") and mime.endswith("+json")):
        return False
    return length is None or 0<=length<=MAX_RESPONSE_BYTES
