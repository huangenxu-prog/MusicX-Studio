import errno
import json
import socket
import tempfile
import threading
import unittest
from pathlib import Path
from .lx_ipc import observe_local, IPCState


class FakeSocket:
    def __init__(self, connect_error=None, send_error=None, chunks=()):
        self.connect_error = connect_error
        self.send_error = send_error
        self.chunks = iter(chunks)
        self.sent = []
    def __enter__(self):
        return self
    def __exit__(self, *args):
        pass
    def settimeout(self, value):
        pass
    def connect(self, path):
        if self.connect_error:
            raise self.connect_error
    def sendall(self, data):
        self.sent.append(data)
        if self.send_error:
            raise self.send_error
    def recv(self, n):
        return next(self.chunks, b"")


class IPCObservationTests(unittest.TestCase):
    def observe(self, fake, **kwargs):
        return observe_local("123", connector=lambda *_: fake, **kwargs)

    def test_only_definite_connect_errors(self):
        for code, state in ((errno.ENOENT, IPCState.CONNECT_UNAVAILABLE),
                            (errno.ECONNREFUSED, IPCState.CONNECT_UNAVAILABLE),
                            (errno.EACCES, IPCState.CONNECT_UNKNOWN),
                            (errno.ETIMEDOUT, IPCState.CONNECT_UNKNOWN)):
            fake = FakeSocket(connect_error=OSError(code, "fixture"))
            self.assertIs(self.observe(fake).state, state)
            self.assertEqual(fake.sent, [])

    def test_partial_send_failure_unknown(self):
        fake = FakeSocket(send_error=BrokenPipeError(errno.EPIPE, "fixture"))
        self.assertIs(self.observe(fake).state, IPCState.SEND_UNKNOWN)
        self.assertEqual(len(fake.sent), 1)

    def test_eof_after_send_unknown(self):
        self.assertIs(self.observe(FakeSocket()).state, IPCState.RECEIVE_UNKNOWN)

    def test_invalid_replies(self):
        for raw in (b"null\n", b"{\n", b'{"track_id":"456","resolved_source":"wy"}\n',
                    b"x"*8193, b'{"track_id":"123","resolved_source":"wy"}\nextra'):
            self.assertIs(self.observe(FakeSocket(chunks=[raw])).state, IPCState.INVALID_REPLY)

    def test_matched_reply_is_not_entitlement(self):
        reply = {"track_id": "123", "resolved_source": "wy", "status": "denied"}
        fake = FakeSocket(chunks=[json.dumps(reply).encode()+b"\n"])
        result = self.observe(fake)
        self.assertIs(result.state, IPCState.MATCHED_REPLY)
        self.assertEqual(result.reply, reply)
        self.assertEqual(json.loads(fake.sent[0]), {"track_id": "123"})

    def test_oversize_request_not_outage(self):
        fake = FakeSocket()
        self.assertIs(self.observe(fake, info={"title":"x"*9000}).state, IPCState.INVALID_REQUEST)
        self.assertFalse(fake.sent)

    def test_real_socket(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = str(Path(tmp)/"worker.sock")
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as listener:
                listener.bind(path)
                listener.listen(1)
                listener.settimeout(2)
                def serve():
                    conn, _ = listener.accept()
                    with conn:
                        conn.settimeout(2)
                        with conn.makefile("rb") as f:
                            f.readline(8193)
                        conn.sendall(b'{"track_id":"123","resolved_source":"wy"}\n')
                worker = threading.Thread(target=serve, daemon=True)
                worker.start()
                result = observe_local("123", path=path)
                worker.join(3)
                self.assertFalse(worker.is_alive())
                self.assertIs(result.state, IPCState.MATCHED_REPLY)
            result = observe_local("123", path=path)
            self.assertIs(result.state, IPCState.CONNECT_UNAVAILABLE)
