import unittest
from .engine_contract import Track, Result, Status
from .coda_engine import CodaEngine
from .coda_dispatch import PrimaryState, PrimaryOutcome, select_playback, fallback_payload


class DispatchIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.calls = []
        self.auth = []
        self.track = Track("wy", "123")
        self.outage = PrimaryOutcome(PrimaryState.PRE_REQUEST_OUTAGE)
        self.reply = dict(version=1, status="ok", platform="wy", source_id="123",
                          quality="128k", expires_in=30,
                          url="https://m10.music.126.net/fixture.mp3",
                          public_full_track_verified=True)
        self.engine = CodaEngine(enabled=True, exchange=self.exchange)

    def exchange(self, request):
        self.calls.append(request)
        return dict(self.reply)

    def authorize(self, track):
        self.auth.append(track)
        return True

    def select(self, primary=None, track=None, **kwargs):
        options = dict(enabled=True, authorize=self.authorize)
        options.update(kwargs)
        return select_playback(track or self.track, primary or self.outage,
                               self.engine, **options)

    def test_disabled_never_checks_authorization_or_calls_backup(self):
        self.assertIsNone(self.select(enabled=False).fallback)
        self.assertEqual(self.calls, [])
        self.assertEqual(self.auth, [])

    def test_primary_success_legacy_payload_unchanged(self):
        payload = dict(url="http://legacy.example.org/audio", expires_in=0)
        outcome = PrimaryOutcome(PrimaryState.SUCCESS, payload)
        selected = self.select(outcome)
        self.assertIs(selected.primary.reply, payload)
        self.assertIsNone(selected.fallback)
        self.assertEqual(self.calls, [])

    def test_denial_and_unknown_never_fall_through(self):
        for state in (PrimaryState.DENIED, PrimaryState.UNKNOWN):
            self.assertIsNone(self.select(PrimaryOutcome(state)).fallback)
        self.assertEqual(self.auth, [])
        self.assertEqual(self.calls, [])

    def test_authorization_mandatory_and_strict(self):
        for authorize in (None, lambda _: False, lambda _: None, lambda _: 1):
            self.assertIsNone(self.select(authorize=authorize).fallback)
        self.assertEqual(self.calls, [])

    def test_real_adapter_contract_and_legacy_wy_shape(self):
        selected = self.select()
        self.assertEqual(selected.fallback.status, Status.OK)
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.auth, [self.track])
        payload = fallback_payload(self.track, selected)
        self.assertEqual(payload["track_id"], "123")
        self.assertEqual(payload["bitrate"], 128000)
        self.assertEqual(payload["provider"], "studio-coda")

    def test_qq_shape(self):
        self.reply.update(platform="tx", source_id="ABC")
        track = Track("tx", "ABC")
        payload = fallback_payload(track, self.select(track=track))
        self.assertEqual(payload["quality"], "128k")
        self.assertEqual(payload["resolved_source"], "tx")
        self.assertNotIn("bitrate", payload)

    def test_backup_failure_preserves_primary(self):
        for changes in ({"status": "denied", "url": None},
                        {"source_id": "456"}, {"quality": "320k"},
                        {"public_full_track_verified": False}):
            old = dict(self.reply)
            self.reply.update(changes)
            selected = self.select()
            self.assertIs(selected.primary, self.outage)
            self.assertIsNone(fallback_payload(self.track, selected))
            self.reply = old

    def test_unsupported_platform_quality_and_id(self):
        for track in (Track("kg", "ABC"), Track("wy", "123", quality="flac"),
                      Track("wy", "bad"), Track("tx", "../ABC")):
            self.assertIsNone(self.select(track=track).fallback)
        self.assertEqual(self.calls, [])
        self.assertEqual(self.auth, [])
