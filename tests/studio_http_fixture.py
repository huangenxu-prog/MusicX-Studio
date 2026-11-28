"""Loopback-only synthetic catalogue for the simulator; no production data or code."""
import json
import ssl
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

disabled = set()
updated = set()


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        session = self.path.split("/")[1]
        if self.path.endswith("/publish"):
            updated.add(session)
            self.send_response(204)
            self.end_headers()
            return
        if self.path.endswith("/offline"):
            disabled.add(session)
            self.send_response(204)
            self.end_headers()
            return
        if session in disabled:
            self.send_error(503)
            return
        item = dict(id="canonical", kind="song", source="wy", sourceID="12345",
                    title="StudioFixtureTrack", artist="Fixture Artist")
        revision = 2 if session in updated else 1
        data = json.dumps(dict(schema=1, revision=revision, sections=[
            dict(id="new", type="new", name="StudioFixtureSection"+str(revision), items=[item])])).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(sys.argv[1], sys.argv[2])
    server = ThreadingHTTPServer(("127.0.0.1", 18734), Handler)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    server.serve_forever()
