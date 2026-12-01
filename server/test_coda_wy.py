import unittest
import tempfile
import threading
import socketserver
from urllib.error import HTTPError, URLError
from unittest.mock import patch
import ssl
from pathlib import Path
from .coda_engine import CodaEngine
from .engine_contract import Track, Status
from .coda_worker import Handler, dispatch
from .coda_wy import resolve_wy, encode_request, normalize_free_url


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

    def test_live_origin_http_normalized_to_https(self):
        for host in ("m10.music.126.net", "m701.music.126.net", "m801.music.126.net"):
            with self.subTest(host=host):
                result = self.resolve(url=f"http://{host}/sample.mp3?fixture=1")
                self.assertEqual(result["status"], "ok")
                self.assertEqual(result["url"], f"https://{host}/sample.mp3?fixture=1")

    def test_unverified_or_unsafe_origins(self):
        for url in ("http://m702.music.126.net/sample.mp3",
                    "http://example.org/sample.mp3",
                    "http://m10.music.126.net:81/sample.mp3",
                    "http://user@m10.music.126.net/sample.mp3",
                    "http://m10.music.126.net/sample.mp3#fragment"):
            self.assertIsNone(normalize_free_url(url))
            self.assertEqual(self.resolve(url=url)["status"], "no_match")

    def test_standard_bitrate_rounding(self):
        for bitrate in (127872, 127998, 128002, 128128):
            with self.subTest(bitrate=bitrate):
                self.assertEqual(self.resolve(br=bitrate)["status"], "ok")
        for bitrate in (127871, 128129, 96000, 320000, None, True, "128000"):
            with self.subTest(bitrate=bitrate):
                self.assertEqual(self.resolve(br=bitrate)["status"], "no_match")

    def test_uncertain_fee_skipped(self):
        self.assertEqual(self.resolve(fee=8)["status"], "no_match")
        self.assertEqual(self.resolve(fee=None)["status"], "no_match")

    def test_denied(self):
        for change in ({"fee": 1}, {"freeTrialInfo": {"end": 30}}, {"code": 403}):
            self.assertEqual(self.resolve(**change)["status"], "denied")

    def test_mismatch(self):
        for change in ({"id": 124}, {"br": 320000}, {"size": 10000},
                       {"url": "https://example.org/file.mp3"}, {"expi": 5}):
            self.assertEqual(self.resolve(**change)["status"], "no_match")

    def test_one_transient_retry_shared_across_stages(self):
        row = dict(id=123, code=200, fee=0, freeTrialInfo=None, br=128000,
                   type="mp3", size=1600000, time=100000, expi=60,
                   url="https://m1.music.126.net/sample.mp3?private=secret")
        calls = []
        def request(*args):
            calls.append("api")
            if len(calls) == 1:
                raise HTTPError(row["url"], 503, "private", {}, None)
            return {"code": 200, "data": [row]}
        def verify(*args):
            calls.append("cdn")
            raise HTTPError(row["url"], 502, "private", {}, None)
        with self.assertLogs("server.coda_wy", level="WARNING") as logs:
            result = resolve_wy("123", "128k", request, verify)
        self.assertEqual(result["status"], "error")
        self.assertEqual(calls, ["api", "api", "cdn"])
        self.assertIn("stage=api event=retry reason=http_503", logs.output[0])
        self.assertIn("stage=cdn_head event=failed reason=http_502", logs.output[-1])
        self.assertNotIn("secret", " ".join(logs.output))

    def test_retry_recovers_on_same_stage(self):
        row = dict(id=123, code=200, fee=0, freeTrialInfo=None, br=128000,
                   type="mp3", size=1600000, time=100000, expi=60,
                   url="https://m1.music.126.net/sample.mp3")
        calls = []
        def verify(*args):
            calls.append(args)
            if len(calls) == 1:
                raise HTTPError(row["url"], 504, "", {}, None)
            return {"size": 1600000, "type": "audio/mpeg"}
        with self.assertLogs("server.coda_wy", level="WARNING"):
            result = resolve_wy("123", "128k", lambda *_: {"code": 200, "data": [row]}, verify)
        self.assertEqual(result["status"], "ok")
        self.assertEqual(len(calls), 2)
        self.assertEqual(calls[0][0], calls[1][0])
        self.assertLessEqual(calls[1][1], calls[0][1])

    def test_no_retry_auth_rate_limit_or_tls(self):
        for error, status in (
            (HTTPError("https://example.org/", 403, "", {}, None), "denied"),
            (HTTPError("https://example.org/", 429, "", {}, None), "error"),
            (URLError(ssl.SSLCertVerificationError("private")), "error"),
        ):
            calls = []
            def request(*args):
                calls.append(1)
                raise error
            with self.assertLogs("server.coda_wy", level="WARNING"):
                result = resolve_wy("123", "128k", request)
            self.assertEqual(result["status"], status)
            self.assertEqual(len(calls), 1)

    def test_no_retry_without_time_budget(self):
        calls = []
        def request(*args):
            calls.append(1)
            raise TimeoutError()
        with patch("server.coda_wy.monotonic", side_effect=[0, 0, 1.7]):
            with self.assertLogs("server.coda_wy", level="WARNING"):
                result = resolve_wy("123", "128k", request, budget=1.8)
        self.assertEqual(result["status"], "timeout")
        self.assertEqual(len(calls), 1)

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
