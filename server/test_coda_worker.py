"""No internet, accounts or audio downloads: deterministic protocol fixtures."""
import unittest
from urllib.error import HTTPError
from .coda_qq import resolve_qq, RPC, _candidates
from .coda_worker import dispatch, WorkerPolicy


class QQPilotTests(unittest.TestCase):
    def fixture(self, *, pay=0, result=0, size=1600000, host="isure.stream.qqmusic.qq.com",
                returned_id="SONG", length=1600000, missing_pay=False, month=0,
                media="MEDIA", path=None, head_error=None):
        calls = []
        name = "M500SONG" + media + ".mp3"

        def transport(method, url, payload, timeout):
            calls.append((method, url))
            if method == "POST":
                return {"code": 0, "songinfo": {"code": 0, "data": {"track_info": {
                    "mid": "SONG", "interval": 100, "pay": {} if missing_pay else {"pay_play": pay, "pay_month": month, "price_track": 0, "price_album": 0},
                    "file": {"media_mid": media, "size_128mp3": size}}}}}
            if method == "GET":
                self.assertEqual(url, RPC)
                self.assertEqual(payload["req_0"]["param"]["filename"], [name])
                return {"code": 0, "req_0": {"code": 0, "data": {
                    "sip": ["https://" + host + "/"],
                    "midurlinfo": [{"songmid": returned_id, "filename": name,
                                    "result": result, "purl": (name if path is None else path) + "?fixture=1"}]}}}
            if head_error is not None:
                raise HTTPError(url, head_error, "", {}, None)
            return {"size": length, "type": "audio/mpeg"}

        return transport, calls

    def test_success(self):
        transport, calls = self.fixture()
        result = resolve_qq("SONG", "128k", transport)
        self.assertEqual(result["status"], "ok")
        self.assertTrue(result["public_full_track_verified"])
        self.assertEqual([x[0] for x in calls], ["POST", "GET", "HEAD"])

    def test_canonical_single_mid_return(self):
        transport, calls = self.fixture(media="SONG", path="M500SONG.mp3")
        result = resolve_qq("SONG", "128k", transport)
        self.assertEqual(result["status"], "ok")
        self.assertTrue(result["url"].endswith("/M500SONG.mp3?fixture=1"))
        self.assertEqual([x[0] for x in calls], ["POST", "GET", "HEAD"])

    def test_canonical_path_rejects_different_ids_and_paths(self):
        for options in (
            {"media": "MEDIA", "path": "M500SONG.mp3"},
            {"media": "SONG", "path": "M500OTHER.mp3"},
            {"media": "SONG", "path": "../M500SONG.mp3"},
            {"media": "SONG", "path": "https://example.org/M500SONG.mp3"},
        ):
            transport, calls = self.fixture(**options)
            self.assertEqual(resolve_qq("SONG", "128k", transport)["status"], "no_match")
            self.assertEqual(len(calls), 2)

    def test_canonical_path_retains_all_gates(self):
        for options, status, count in (
            ({"pay": 1}, "denied", 1),
            ({"result": 104003}, "denied", 2),
            ({"head_error": 403}, "denied", 3),
            ({"length": 100}, "no_match", 3),
        ):
            transport, calls = self.fixture(media="SONG", path="M500SONG.mp3", **options)
            self.assertEqual(resolve_qq("SONG", "128k", transport)["status"], status)
            self.assertEqual(len(calls), count)

    def test_paid_track_stops_before_vkey(self):
        transport, calls = self.fixture(pay=1)
        self.assertEqual(resolve_qq("SONG", "128k", transport)["status"], "denied")
        self.assertEqual(len(calls), 1)

    def test_conflicting_payment_metadata(self):
        transport, calls = self.fixture(month=1)
        self.assertEqual(resolve_qq("SONG", "128k", transport)["status"], "no_match")
        self.assertEqual(len(calls), 1)

    def test_known_http_base_normalized_only_to_https(self):
        name = "M500SONGMEDIA.mp3"
        path = name + "?fixture=1"
        self.assertEqual(_candidates(path, ["http://aqqmusic.tc.qq.com/",
                                           "http://sjy6.stream.qqmusic.qq.com/"], name),
                         ["https://aqqmusic.tc.qq.com/" + path,
                          "https://sjy6.stream.qqmusic.qq.com/" + path])
        self.assertEqual(_candidates(path, ["http://example.org/",
                                           "http://aqqmusic.tc.qq.com:81/"], name), [])
        for bad in ("//example.org/" + name, "../" + name, "other.mp3",
                    "http://aqqmusic.tc.qq.com/" + name):
            self.assertEqual(_candidates(bad, ["http://aqqmusic.tc.qq.com/"], name), [])

    def test_missing_permission_metadata(self):
        transport, calls = self.fixture(missing_pay=True)
        self.assertEqual(resolve_qq("SONG", "128k", transport)["status"], "no_match")
        self.assertEqual(len(calls), 1)

    def test_upstream_denial(self):
        transport, calls = self.fixture(result=104003)
        self.assertEqual(resolve_qq("SONG", "128k", transport)["status"], "denied")
        self.assertEqual(len(calls), 2)

    def test_wrong_song_or_cdn(self):
        for options in ({"returned_id": "OTHER"}, {"host": "example.org"}):
            transport, calls = self.fixture(**options)
            self.assertEqual(resolve_qq("SONG", "128k", transport)["status"], "no_match")
            self.assertEqual(len(calls), 2)

    def test_preview_or_size_mismatch(self):
        transport, _ = self.fixture(length=200000)
        self.assertEqual(resolve_qq("SONG", "128k", transport)["status"], "no_match")

    def test_worker_rejects_other_platform_and_quality(self):
        for platform, quality in (("kw", "128k"), ("tx", "flac")):
            result = dispatch({"version": 1, "platform": platform, "source_id": "SONG",
                               "quality": quality}, lambda *_: self.fail("unexpected resolve"))
            self.assertEqual(result["status"], "no_match")

    def test_worker_envelope(self):
        result = dispatch({"version": 1, "platform": "tx", "source_id": "SONG",
                           "quality": "128k"}, lambda *_: {"status": "denied"})
        self.assertEqual(result, {"version": 1, "platform": "tx", "source_id": "SONG",
                                  "status": "denied"})


class WorkerPolicyTests(unittest.TestCase):
    def setUp(self):
        self.now = 100
        self.policy = WorkerPolicy(clock=lambda: self.now, capacity=2)
        self.calls = 0
        self.status = "ok"

    def request(self, sid="123", platform="wy"):
        return dict(version=1, platform=platform, source_id=sid, quality="128k")

    def call(self, request):
        self.calls += 1
        result = dict(request, status=self.status)
        if self.status == "ok":
            result.update(url="https://audio.example.org/sample.mp3",
                          expires_in=30, public_full_track_verified=True)
        return result

    def test_short_cache_and_countdown(self):
        req = self.request()
        self.assertEqual(self.policy.resolve(req, self.call)["status"], "ok")
        self.now += 3
        self.assertEqual(self.policy.resolve(req, self.call)["expires_in"], 26)
        self.assertEqual(self.calls, 1)
        self.now += 5
        self.policy.resolve(req, self.call)
        self.assertEqual(self.calls, 2)

    def test_no_cache_denial_or_missing_verification(self):
        req = self.request()
        self.status = "denied"
        for _ in range(5):
            self.assertEqual(self.policy.resolve(req, self.call)["status"], "denied")
        self.assertEqual(self.calls, 5)
        self.status = "ok"
        def unverified(r):
            result = self.call(r)
            result.pop("public_full_track_verified")
            return result
        self.policy.resolve(req, unverified)
        self.policy.resolve(req, unverified)
        self.assertEqual(self.calls, 7)

    def test_bounded_cache(self):
        for sid in ("123", "124", "125"):
            self.policy.resolve(self.request(sid), self.call)
        self.assertEqual(len(self.policy.cache), 2)
        self.policy.resolve(self.request("123"), self.call)
        self.assertEqual(self.calls, 4)

    def test_platform_circuit_and_recovery(self):
        self.policy.resolve(self.request(), self.call)
        self.status = "timeout"
        for _ in range(3):
            self.policy.resolve(self.request("124"), self.call)
        self.assertEqual(self.policy.resolve(self.request(), self.call)["status"], "error")
        self.assertEqual(self.calls, 4)
        self.status = "ok"
        self.assertEqual(self.policy.resolve(self.request("ABC", "tx"), self.call)["status"], "ok")
        self.now += 10
        self.assertEqual(self.policy.resolve(self.request(), self.call)["status"], "ok")
        self.assertEqual(self.calls, 6)

    def test_quality_and_platform_key_separation(self):
        self.policy.resolve(self.request(), self.call)
        self.policy.resolve(self.request("123", "tx"), self.call)
        self.assertEqual(self.calls, 2)


if __name__ == "__main__":
    unittest.main()
