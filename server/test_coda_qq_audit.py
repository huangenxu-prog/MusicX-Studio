import sqlite3
import tempfile
import unittest
from pathlib import Path
from urllib.error import HTTPError
from .coda_qq_audit import classify, sample_ids, audit


def fixture(sid="abc"):
    return {"code": 0, "songinfo": {"code": 0, "data": {"track_info": {
        "mid": sid, "interval": 100, "file": {"media_mid": "xyz", "size_128mp3": 1600000},
        "pay": {"pay_play": 0, "pay_month": 0, "price_track": 0, "price_album": 0}
    }}}}


class AuditTests(unittest.TestCase):
    def test_classification(self):
        d = fixture()
        self.assertEqual(classify(d, "abc"), "candidate")
        self.assertEqual(classify(d, "other"), "identity_mismatch")
        pay = d["songinfo"]["data"]["track_info"]["pay"]
        pay["price_track"] = 200
        self.assertEqual(classify(d, "abc"), "payment_metadata_conflict")
        pay["pay_play"] = 1
        self.assertEqual(classify(d, "abc"), "play_restricted")
        del pay["pay_month"]
        self.assertEqual(classify(d, "abc"), "payment_metadata_missing")

    def test_sample_reproducible(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "catalog.db"
            with sqlite3.connect(path) as db:
                db.execute("CREATE TABLE variant(platform, kind, original)")
                db.executemany("INSERT INTO variant VALUES(?,?,?)",
                               [("tx", "song", str(i)) for i in range(80)])
            first = sample_ids(path, 20, 42)
            self.assertEqual(len(set(first)), 20)
            self.assertEqual(first, sample_ids(path, 20, 42))

    def test_rate_limit_stops(self):
        calls = []
        def transport(*args):
            calls.append(args)
            raise HTTPError("https://example.org", 429, "", {}, None)
        result = audit(["abc", "def"], transport, lambda _: None)
        self.assertEqual(result["checked"], 1)
        self.assertEqual(result["stopped"], "http_429")
        self.assertEqual(len(calls), 1)

    def test_metadata_only(self):
        calls = []
        def transport(method, url, payload, timeout):
            calls.append((method, payload))
            return fixture(payload["songinfo"]["param"]["song_mid"])
        result = audit(["abc", "def"], transport, lambda _: None)
        self.assertEqual(result["candidates"], ["abc", "def"])
        self.assertEqual(len(calls), 2)
        self.assertTrue(all(method == "POST" and "songinfo" in payload for method, payload in calls))
