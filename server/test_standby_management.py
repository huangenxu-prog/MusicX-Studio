import errno
import os
import socket
import unittest
from unittest.mock import MagicMock, patch
from . import standby_management as m


class StandbyTests(unittest.TestCase):
    def setUp(self):
        m._CACHE = None
        self.addCleanup(setattr, m, "_CACHE", None)

    def test_disabled_no_connections(self):
        with patch.dict(os.environ, {}, clear=True), patch.object(m, "probe") as p:
            result = m.status()
        p.assert_not_called()
        self.assertFalse(result["automatic_failover"])
        self.assertFalse(result["engines"][1]["playback_enabled"])
        self.assertEqual(result["engines"][1]["transport"], "not_checked")

    def test_enabled_health_only_cached(self):
        with patch.dict(os.environ, {"STUDIO_ENGINE_HEALTH_CHECKS":"1", "STUDIO_LX_PLAYBACK":"1"}, clear=True), patch.object(m, "probe", return_value="unavailable") as p, patch.object(m, "standby_service_state", return_value="active") as service:
            first = m.status()
            self.assertEqual(first, m.status())
        p.assert_called_once_with("/run/musicxstudio-lx/resolve.sock")
        service.assert_called_once()
        self.assertEqual(first["mode"], "primary_only")
        self.assertEqual(first["engines"][1]["service_state"], "active")
        self.assertEqual(first["engines"][1]["transport"], "not_checked")
        self.assertFalse(first["automatic_failover"])
        self.assertFalse(first["engines"][1]["playback_enabled"])

    def test_cache_expires(self):
        with patch.dict(os.environ, {"STUDIO_ENGINE_HEALTH_CHECKS":"1"}, clear=True), patch.object(m, "monotonic", side_effect=[0,0,16,16]), patch.object(m, "standby_service_state", side_effect=["failed","active"]):
            self.assertEqual(m.status()["engines"][1]["service_state"], "failed")
            self.assertEqual(m.status()["engines"][1]["service_state"], "active")

    def test_standby_status_fixed_read_only_command(self):
        from subprocess import CompletedProcess
        with patch.object(m.subprocess, "run", return_value=CompletedProcess([],0,"active\n","")) as run:
            self.assertEqual(m.standby_service_state(), "active")
        args, kwargs = run.call_args
        self.assertEqual(args[0], ["/usr/bin/systemctl","show","--no-pager","--property=ActiveState","--value","musicxstudio-coda.service"])
        self.assertEqual(kwargs["timeout"], 0.5)
        self.assertFalse(kwargs.get("shell", False))

    def test_standby_state_unknown_on_error(self):
        from subprocess import CompletedProcess, TimeoutExpired
        for outcome in [CompletedProcess([],1,"active\n",""),CompletedProcess([],0,"unexpected\n",""),TimeoutExpired([],0.5),PermissionError()]:
            with patch.object(m.subprocess,"run") as run:
                if isinstance(outcome,Exception):run.side_effect=outcome
                else:run.return_value=outcome
                self.assertEqual(m.standby_service_state(),"unknown")

    def test_probe_never_writes(self):
        conn = MagicMock()
        conn.__enter__.return_value = conn
        with patch.object(m.socket, "socket", return_value=conn):
            self.assertEqual(m.probe("/private"), "reachable")
        conn.connect.assert_called_once_with("/private")
        conn.send.assert_not_called()
        conn.sendall.assert_not_called()
        conn.recv.assert_not_called()

    def test_probe_errors(self):
        for exc, expected in [(FileNotFoundError(errno.ENOENT,"private"),"unavailable"), (ConnectionRefusedError(errno.ECONNREFUSED,"private"),"unavailable"), (PermissionError(errno.EACCES,"private"),"unknown"), (socket.timeout(),"unknown")]:
            conn = MagicMock()
            conn.__enter__.return_value = conn
            conn.connect.side_effect = exc
            with patch.object(m.socket,"socket",return_value=conn):
                self.assertEqual(m.probe("/private"), expected)

    def test_route_requires_admin(self):
        from fastapi.testclient import TestClient
        from .app import app
        with patch.object(m, "status") as p:
            response = TestClient(app).get("/admin/engines")
        self.assertEqual(response.status_code, 401)
        p.assert_not_called()

    def test_authenticated_route(self):
        from fastapi.testclient import TestClient
        from .app import app
        from hashlib import scrypt
        salt = b"test-salt"
        auth = salt.hex()+"."+scrypt(b"test-password",salt=salt,n=16384,r=8,p=1).hex()
        with patch.dict(os.environ, {"STUDIO_AUTH":auth},clear=True):
            response = TestClient(app).get("/admin/engines",auth=("admin","test-password"))
        self.assertEqual(response.status_code,200)
        self.assertEqual(response.headers["cache-control"],"no-store")
        self.assertFalse(response.json()["automatic_failover"])
