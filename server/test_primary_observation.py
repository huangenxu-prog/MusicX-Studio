"""Offline diagnostics only; no provider traffic or fallback calls."""
import errno
import json
import socket
import unittest
from unittest.mock import MagicMock, patch
from . import lx_ipc


class PrimaryObservationTests(unittest.TestCase):
    def check(self, configure, expected, *, error=None, result=None):
        conn = MagicMock()
        conn.__enter__.return_value = conn
        configure(conn)
        with patch.object(lx_ipc.socket, "socket", return_value=conn), self.assertLogs("uvicorn.error", level="INFO") as logs:
            if error is None:
                self.assertEqual(lx_ipc.resolve_local("123"), result)
            else:
                with self.assertRaises(error):
                    lx_ipc.resolve_local("123")
        self.assertIn(expected, logs.output[-1])
        self.assertNotIn("private-fixture", logs.output[-1])
        self.assertNotIn("123", logs.output[-1].split("phase=")[-1])

    def test_missing_socket(self):
        self.check(lambda c: setattr(c.connect, "side_effect", FileNotFoundError(errno.ENOENT, "private-fixture")),
                   "phase=connect observation=local_connect_unavailable", error=FileNotFoundError)

    def test_refused_socket(self):
        self.check(lambda c: setattr(c.connect, "side_effect", ConnectionRefusedError(errno.ECONNREFUSED, "private-fixture")),
                   "phase=connect observation=local_connect_unavailable", error=ConnectionRefusedError)

    def test_permission_failure_unknown(self):
        self.check(lambda c: setattr(c.connect, "side_effect", PermissionError(errno.EACCES, "private-fixture")),
                   "phase=connect observation=unknown", error=PermissionError)

    def test_connect_timeout_unknown(self):
        self.check(lambda c: setattr(c.connect, "side_effect", socket.timeout()),
                   "phase=connect observation=unknown", error=TimeoutError)

    def test_write_failure_unknown(self):
        self.check(lambda c: setattr(c.sendall, "side_effect", BrokenPipeError()),
                   "phase=send observation=unknown", error=BrokenPipeError)

    def test_receive_timeout_unknown(self):
        self.check(lambda c: setattr(c.recv, "side_effect", socket.timeout()),
                   "phase=receive observation=unknown", error=TimeoutError)

    def test_eof_unknown(self):
        self.check(lambda c: setattr(c.recv, "return_value", b""),
                   "phase=receive observation=unknown", error=ConnectionError)

    def test_null_not_denial_or_outage(self):
        self.check(lambda c: setattr(c.recv, "return_value", b"null\n"),
                   "phase=complete observation=null_reply")

    def test_malformed_unknown(self):
        self.check(lambda c: setattr(c.recv, "return_value", b"private-fixture\n"),
                   "phase=decode observation=unknown", error=ValueError)

    def test_mismatch_unknown(self):
        self.check(lambda c: setattr(c.recv, "return_value", b'{"track_id":"456","resolved_source":"wy"}\n'),
                   "phase=identity observation=unknown", error=ValueError)

    def test_matched_reply(self):
        row = {"track_id":"123", "resolved_source":"wy"}
        self.check(lambda c: setattr(c.recv, "return_value", json.dumps(row).encode()+b"\n"),
                   "phase=complete observation=matched_reply", result=row)

    def test_busy_stays_busy(self):
        with patch.object(lx_ipc._SLOTS, "acquire", return_value=False), self.assertLogs("uvicorn.error", level="INFO") as logs:
            with self.assertRaises(TimeoutError):
                lx_ipc.resolve_local("123")
        self.assertIn("status=busy", logs.output[-1])
        self.assertIn("phase=admission observation=local_busy", logs.output[-1])
