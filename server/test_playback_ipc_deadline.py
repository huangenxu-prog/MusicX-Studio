"""Offline contract tests; no real music URLs or upstream requests."""
import json,socket,tempfile,threading,time,unittest
from unittest.mock import patch
from pathlib import Path
from . import lx_ipc

class PlaybackIPCTests(unittest.TestCase):
    def exchange(self,chunks,delay=0):
        with tempfile.TemporaryDirectory() as d:
            path=str(Path(d)/"ipc.sock")
            with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as server:
                server.bind(path);server.listen(1)
                def run():
                    with server.accept()[0] as conn:
                        conn.recv(8192)
                        for chunk in chunks:
                            time.sleep(delay)
                            try:conn.sendall(chunk)
                            except OSError:break
                th=threading.Thread(target=run,daemon=True);th.start()
                try:return lx_ipc.resolve_local("123",path=path)
                finally:th.join(timeout=1)
    def test_null_is_no_match(self):
        self.assertIsNone(self.exchange([b"null\n"]))
    def test_success(self):
        row={"track_id":"123","resolved_source":"wy","quality":"128k"}
        self.assertEqual(self.exchange([json.dumps(row).encode()+b"\n"]),row)
    def test_bad_identity(self):
        with self.assertRaises(ValueError):
            self.exchange([b'{"track_id":"456","resolved_source":"wy"}\n'])
    def test_eof_is_transient(self):
        with self.assertRaises(ConnectionError):self.exchange([])
    def test_absolute_deadline(self):
        with patch.object(lx_ipc,"_TIMEOUT",.08):
            with self.assertRaises(TimeoutError):self.exchange([b"n",b"u",b"l",b"l\n"],.04)
    def test_busy_is_transient(self):
        with patch.object(lx_ipc,"_SLOTS",threading.BoundedSemaphore(1)):
            lx_ipc._SLOTS.acquire()
            with self.assertRaises(TimeoutError):lx_ipc.resolve_local("123",path="/unused")
            lx_ipc._SLOTS.release()

if __name__=="__main__":unittest.main()
