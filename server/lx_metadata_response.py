"""Bounded metadata response decoder. No network or source execution.
Transport integration is intentionally separate; callers must close rejected
responses without consuming their bodies.
"""
import json
from .lx_network_policy import allowed_response, MAX_RESPONSE_BYTES

class RejectedResponse(ValueError):
    pass

def decode_metadata_response(method, response):
    headers = response.headers
    content_type = headers.get("Content-Type", "")
    encoding = headers.get("Content-Encoding", "identity").strip().lower()
    raw_length = headers.get("Content-Length")
    try:
        length = int(raw_length) if raw_length is not None else None
    except (ValueError, TypeError):
        raise RejectedResponse("invalid length") from None
    if length is not None and length < 0:
        raise RejectedResponse("invalid length")
    if not allowed_response(method, response.status, content_type, length):
        raise RejectedResponse("response policy rejected")
    if method == "HEAD":
        return {"statusCode": response.status, "body": None}
    if encoding != "identity":
        raise RejectedResponse("compressed response rejected")
    body = bytearray()
    while True:
        chunk = response.read(min(16384, MAX_RESPONSE_BYTES + 1 - len(body)))
        if not chunk:
            break
        body.extend(chunk)
        if len(body) > MAX_RESPONSE_BYTES:
            raise RejectedResponse("response too large")
    if length is not None and len(body) != length:
        raise RejectedResponse("response length mismatch")
    try:
        value = json.loads(body.decode("utf-8"))
    except (UnicodeError, ValueError, RecursionError):
        raise RejectedResponse("invalid JSON") from None
    return {"statusCode": response.status, "body": value}
