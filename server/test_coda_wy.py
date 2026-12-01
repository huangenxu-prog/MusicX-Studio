import unittest
import tempfile
import threading
import socketserver
from pathlib import Path
from .coda_engine import CodaEngine
from .engine_contract import Track, Status
from .coda_worker import Handler, dispatch
from .coda_wy import resolve_wy, encode_request


class WyTests(unittest.TestCase):
    def resolve(self, **change):
        row = dict(id=123, code=200, fee=0, freeTrialInfo=None, br=128000,
                   type="mp3", size=1600000, time=100000, expi=60,
                   url="https://m1.music.126.net/sample.mp3")
        row.update(change)
        return resolve_wy("123", "128k", lambda *_: {"code": 200, "data": [row]},
                          lambda *_: {"size": 1600000, "type": "audio/mpeg"})

    def test_standard(self):
        self.assertEqual(self.resolve()["status"], "ok")

    def test_denied(self):
        for change in ({"fee": 1}, {"freeTrialInfo": {"end": 30}}, {"code": 403}):
            self.assertEqual(self.resolve(**change)["status"], "denied")

    def test_mismatch(self):
        for change in ({"id": 124}, {"br": 320000}, {"size": 10000},
                       {"url": "https://example.org/file.mp3"}, {"expi": 5}):
            self.assertEqual(self.resolve(**change)["status"], "no_match")

    def test_encrypt(self):
        result = encode_request("123", 2)
        self.assertRegex(result.decode(), r"^params=[0-9A-F]+$")
        self.assertEqual((len(result) - 7) % 32, 0)

    def test_dispatch(self):
        request = {"version": 1, "platform": "wy", "source_id": "123", "quality": "128k"}
        result = dispatch(request, wy_resolver=lambda *_: {"status": "denied"})
        self.assertEqual(result["status"], "denied")


class SocketTests(unittest.TestCase):
    def test_real_unix_socket(self):
        with tempfile.TemporaryDirectory() as d:
            path = str(Path(d) / "resolve.sock")
            with socketserver.UnixStreamServer(path, Handler) as server:
                thread = threading.Thread(target=server.handle_request, daemon=True)
                server.timeout = 2
                thread.start()
                # Unsupported tier takes the real IPC path but never contacts the network.
                result = CodaEngine(path=path, enabled=True).resolve(Track("tx", "SONG", quality="flac"))
                thread.join(3)
                self.assertFalse(thread.is_alive())
                self.assertEqual(result.status, Status.NO_MATCH)
