"""Offline dual-engine socket acceptance; synthetic responses, no media or network."""
import json
import socketserver
import tempfile
import threading
import unittest
from pathlib import Path
from .coda_dispatch import PrimaryOutcome, PrimaryState, select_playback, fallback_payload
from .coda_engine import CodaEngine
from .engine_contract import Track
from .lx_ipc import observe_local, IPCState


class FixtureHandler(socketserver.StreamRequestHandler):
    def handle(self):
        self.connection.settimeout(1)
        raw = self.rfile.readline(8193)
        request = json.loads(raw)
        self.server.requests.append(request)
        reply = self.server.reply(request)
        self.wfile.write(json.dumps(reply).encode() + b"\n")


class SocketAcceptanceTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.track = Track("wy", "123")
        self.auth_calls = []

    def listen(self, name, reply):
        path = str(self.root / name)
        server = socketserver.UnixStreamServer(path, FixtureHandler)
        server.requests = []
        server.reply = reply
        thread = threading.Thread(target=server.serve_forever,
                                  kwargs={"poll_interval": 0.01}, daemon=True)
        thread.start()
        def close():
            server.shutdown()
            server.server_close()
            thread.join(2)
        self.addCleanup(close)
        return path, server

    def authorize_fixture(self, track):
        self.auth_calls.append(track)
        return track == self.track

    def backup(self, **changes):
        def reply(req):
            result = dict(version=1, status="ok", platform=req["platform"],
                          source_id=req["source_id"], quality=req["quality"],
                          expires_in=30, public_full_track_verified=True,
                          url="https://example.org/synthetic-fixture.mp3")
            result.update(changes)
            return result
        path, server = self.listen("backup.sock", reply)
        return CodaEngine(path=path, enabled=True, timeout=0.5), server

    def fixture_outage(self):
        # This fixture has exactly one primary IPC attempt and no native
        # chain. Do not use this inference in the real production chain.
        obs = observe_local(self.track.source_id, path=str(self.root / "missing.sock"),
                            timeout=0.5)
        self.assertIs(obs.state, IPCState.CONNECT_UNAVAILABLE)
        return PrimaryOutcome(PrimaryState.PRE_REQUEST_OUTAGE, {"status": 503})

    def test_real_ipc_backup_and_response_contract(self):
        primary = self.fixture_outage()
        secondary, server = self.backup()
        selected = select_playback(self.track, primary, secondary, enabled=True,
                                   authorize=self.authorize_fixture)
        payload = fallback_payload(self.track, selected)
        self.assertEqual(payload["track_id"], "123")
        self.assertEqual(payload["resolved_source"], "wy")
        self.assertEqual(payload["bitrate"], 128000)
        self.assertEqual(payload["expires_in"], 30)
        self.assertEqual(payload["provider"], "studio-coda")
        self.assertEqual(len(server.requests), 1)
        self.assertEqual(self.auth_calls, [self.track])

    def test_default_disabled_and_no_authorization_never_contact_backup(self):
        primary = self.fixture_outage()
        secondary, server = self.backup()
        for enabled, authorize in ((False, self.authorize_fixture), (True, None),
                                   (True, lambda _: False)):
            selected = select_playback(self.track, primary, secondary,
                                       enabled=enabled, authorize=authorize)
            self.assertIs(selected.primary, primary)
            self.assertIsNone(selected.fallback)
        self.assertEqual(server.requests, [])
        self.assertEqual(self.auth_calls, [])

    def test_real_primary_reply_does_not_trigger_backup(self):
        path, first = self.listen("primary.sock", lambda _: {
            "track_id": "123", "resolved_source": "wy", "status": "denied"})
        observed = observe_local("123", path=path, timeout=0.5)
        self.assertIs(observed.state, IPCState.MATCHED_REPLY)
        secondary, server = self.backup()
        for state in (PrimaryState.UNKNOWN, PrimaryState.DENIED):
            primary = PrimaryOutcome(state, observed.reply)
            selected = select_playback(self.track, primary, secondary, enabled=True,
                                       authorize=self.authorize_fixture)
            self.assertIs(selected.primary.reply, observed.reply)
            self.assertIsNone(selected.fallback)
        self.assertEqual(len(first.requests), 1)
        self.assertEqual(server.requests, [])
        self.assertEqual(self.auth_calls, [])

    def test_backup_denial_preserves_primary_error(self):
        primary = self.fixture_outage()
        secondary, server = self.backup(status="denied", url=None)
        selected = select_playback(self.track, primary, secondary, enabled=True,
                                   authorize=self.authorize_fixture)
        self.assertIs(selected.primary, primary)
        self.assertIsNone(fallback_payload(self.track, selected))
        self.assertEqual(len(server.requests), 1)

    def test_backup_socket_missing_preserves_primary_error(self):
        primary = self.fixture_outage()
        secondary = CodaEngine(path=str(self.root / "missing-backup.sock"),
                               enabled=True, timeout=0.5)
        selected = select_playback(self.track, primary, secondary, enabled=True,
                                   authorize=self.authorize_fixture)
        self.assertIs(selected.primary, primary)
        self.assertIsNone(selected.fallback)
