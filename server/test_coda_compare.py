import json
import sqlite3
import tempfile
import unittest
from pathlib import Path
from urllib.error import HTTPError
from .coda_compare import baseline, compare, catalog_tracks, summarize, baseline_shape
from .engine_contract import Result, Status, Track

OK = Result(Status.OK, "https://audio.example.org/test.mp3", "128k", 30)


class Fake:
    def __init__(self):
        self.calls = 0
    def resolve(self, track):
        self.calls += 1
        return OK


class CompareTests(unittest.TestCase):
    def test_skip_denied_or_unavailable(self):
        fake = Fake()
        rows = compare([Track("wy", "123")], lambda _: Result(Status.DENIED), fake)
        self.assertEqual(fake.calls, 0)
        self.assertEqual(rows[0]["coda"], "skipped")
        self.assertEqual(summarize(rows)["platforms"]["wy"]["coda_tested"], 0)

    def test_compare_only_baseline_valid(self):
        fake = Fake()
        rows = compare([Track("tx", "ABC")], lambda _: OK, fake)
        self.assertEqual(fake.calls, 1)
        self.assertEqual(summarize(rows)["platforms"]["tx"]["coda_overlap_ok"], 1)
        self.assertNotIn("https://", json.dumps(rows))

    def test_baseline_legacy(self):
        t = Track("wy", "123")
        data = dict(track_id="123", resolved_source="wy", bitrate=128000,
                    url=OK.url, expires_in=30)
        self.assertEqual(baseline(t, 8734, lambda _: data).status, Status.OK)
        self.assertEqual(baseline(t, 8734, lambda _: dict(data, bitrate=320000)).status, Status.ERROR)
        self.assertEqual(baseline(t, 8734, lambda _: dict(data, track_id="124")).status, Status.ERROR)

    def test_legacy_observation_requires_explicit_samples(self):
        track = Track("wy", "123")
        for url in ("http://audio.example.org/test.mp3", "https://audio.example.org/test.mp3"):
            data = dict(track_id="123", resolved_source="wy", quality="128k", url=url, expires_in=0)
            result = baseline(track, 8734, lambda _: data)
            self.assertEqual(baseline_shape(result), "legacy")
            fake = Fake()
            rows = compare([track], lambda _: result, fake)
            self.assertEqual(fake.calls, 0)
            rows = compare([track], lambda _: result, fake, explicit_samples=True)
            self.assertEqual(fake.calls, 1)
            self.assertEqual(rows[0]["baseline_shape"], "legacy")
            self.assertNotIn(url, json.dumps(rows))

    def test_unsafe_legacy_shape_rejected(self):
        for url in ("http://127.0.0.1/test.mp3", "http://user@audio.example.org/test.mp3",
                    "http://audio.example.org:81/test.mp3", "http://host.local/test.mp3"):
            self.assertEqual(baseline_shape(Result(Status.OK, url, "128k", 0)), "none")

    def test_404_is_conservative(self):
        def fail(url):
            raise HTTPError(url, 404, "missing", {}, None)
        self.assertEqual(baseline(Track("tx", "ABC"), 8734, fail).status, Status.DENIED)

    def test_catalog_limit_and_ids(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "catalog.db"
            with sqlite3.connect(path) as db:
                db.execute("CREATE TABLE variant(platform, kind, original)")
                db.executemany("INSERT INTO variant VALUES(?,?,?)", [
                    ("wy","song","123"), ("wy","song","124"), ("wy","song","bad"),
                    ("tx","song","ABC"), ("tx","song","A/B"), ("tx","album","DEF")])
            self.assertEqual([(t.platform,t.source_id) for t in catalog_tracks(path, 1)],
                             [("wy","123"),("tx","ABC")])
