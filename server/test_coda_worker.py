"""No internet, accounts or audio downloads: deterministic protocol fixtures."""
import unittest
from .coda_qq import resolve_qq, RPC, _candidates
from .coda_worker import dispatch


class QQPilotTests(unittest.TestCase):
    def fixture(self, *, pay=0, result=0, size=1600000, host="isure.stream.qqmusic.qq.com",
                returned_id="SONG", length=1600000, missing_pay=False, month=0):
        calls = []
        name = "M500SONGMEDIA.mp3"

        def transport(method, url, payload, timeout):
            calls.append((method, url))
            if method == "POST":
                return {"code": 0, "songinfo": {"code": 0, "data": {"track_info": {
                    "mid": "SONG", "interval": 100, "pay": {} if missing_pay else {"pay_play": pay, "pay_month": month, "price_track": 0, "price_album": 0},
                    "file": {"media_mid": "MEDIA", "size_128mp3": size}}}}}
            if method == "GET":
                self.assertEqual(url, RPC)
                self.assertEqual(payload["req_0"]["param"]["filename"], [name])
                return {"code": 0, "req_0": {"code": 0, "data": {
                    "sip": ["https://" + host + "/"],
                    "midurlinfo": [{"songmid": returned_id, "filename": name,
                                    "result": result, "purl": name + "?fixture=1"}]}}}
            return {"size": length, "type": "audio/mpeg"}

        return transport, calls

    def test_success(self):
        transport, calls = self.fixture()
        result = resolve_qq("SONG", "128k", transport)
        self.assertEqual(result["status"], "ok")
        self.assertTrue(result["public_full_track_verified"])
        self.assertEqual([x[0] for x in calls], ["POST", "GET", "HEAD"])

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


if __name__ == "__main__":
    unittest.main()
