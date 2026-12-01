"""Offline contract tests. No upstream requests or production credentials."""
import unittest
from .coda_engine import CodaEngine
from .engine_contract import Dispatcher, Result, Status, Track


class CodaContractTests(unittest.TestCase):
    def setUp(self):
        self.track = Track("tx", "fixture-id", quality="128k")
        self.reply = dict(version=1, status="ok", platform="tx",
                          source_id="fixture-id", quality="128k",
                          public_full_track_verified=True,
                          url="https://audio.example.org/fixture.mp3",
                          expires_in=30)

    def engine(self, **changes):
        return CodaEngine(enabled=True, exchange=lambda _: dict(self.reply, **changes))

    def test_disabled_by_default(self):
        def unexpected(_):
            self.fail("disabled engine made a request")
        self.assertEqual(CodaEngine(exchange=unexpected).resolve(self.track).status,
                         Status.DISABLED)

    def test_verified_reply(self):
        self.assertEqual(self.engine().resolve(self.track).status, Status.OK)

    def test_identity_quality_permission_and_url(self):
        for change in (dict(source_id="wrong"), dict(platform="wy"),
                       dict(quality="320k"), dict(public_full_track_verified=False),
                       dict(expires_in=301), dict(expires_in=True),
                       dict(url="http://audio.example.org/a"),
                       dict(url="https://127.0.0.1/a")):
            with self.subTest(change=change):
                self.assertEqual(self.engine(**change).resolve(self.track).status,
                                 Status.ERROR)

    def test_denial_is_terminal(self):
        engine = self.engine(status="denied", url=None)
        class Unreachable:
            name = "fallback"
            def resolve(self, track):
                raise AssertionError("permission denial must stop dispatch")
        dispatcher = Dispatcher((engine, Unreachable()))
        self.assertEqual(dispatcher.resolve(self.track).status, Status.DENIED)
        self.assertEqual(len(dispatcher.report()), 1)

    def test_timeout(self):
        def timeout(_):
            raise TimeoutError()
        engine = CodaEngine(enabled=True, exchange=timeout)
        self.assertEqual(engine.resolve(self.track).status, Status.TIMEOUT)

    def test_unsupported_platform(self):
        self.assertEqual(self.engine().resolve(Track("kw", "fixture-id")).status,
                         Status.NO_MATCH)


if __name__ == "__main__":
    unittest.main()
