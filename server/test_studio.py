import hashlib
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient
from . import catalog as c
from .app import app
from .worker import backup


def song(p,id,title="同一首歌",artist="乐队",duration=180):
    return dict(source=p,sourceID=id,kind="song",title=title,artist=artist,album="唱片",duration=duration)


class StudioTest(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        digest=hashlib.scrypt(b"test-only",salt=b"test",n=16384,r=8,p=1).hex()
        env=patch.dict(os.environ,STUDIO_DB=self.tmp.name+"/db",STUDIO_AUTH=b"test".hex()+"."+digest)
        env.start();self.addCleanup(env.stop)
        self.db=c.connect();self.addCleanup(self.db.close);c.init(self.db)
        self.client=TestClient(app);self.addCleanup(self.client.close)

    def test_identity(self):
        rid=c.record(self.db,song("wy","1"))
        self.assertEqual(rid,c.record(self.db,song("tx","2",duration=181)))
        for i,change in enumerate([dict(title="同一首歌 (Live)"),dict(artist="另一乐队"),dict(duration=191),dict(title="同一首歌 Remix"),dict(album="重制版")]):
            self.assertNotEqual(rid,c.record(self.db,dict(song("kw",str(i)),**change)))
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM variant WHERE rid=?",(rid,)).fetchone()[0],2)

    def test_publish_failure_rollback_and_modes(self):
        db=self.db
        def collect(items):
            with db:
                c.ingest(db,"wy","new",[dict(source="wy",sourceID="chart",kind="chart",title="榜",tracks=items)])
        collect([song("wy","1")])
        with db:c.release(db)
        cfg=c.defaults("new",0)
        rid=list(c.pool(db,cfg))[0]
        for mode in ["manual","mixed"]:
            cfg.update(mode=mode,choices=[dict(id=rid,state="lock")],count=1)
            with db:
                db.execute("UPDATE section SET draft=? WHERE id='new'",(c.dump(cfg),))
                c.release(db,manual=True)
            collect([song("wy","4",title="其他")])
            with db:c.release(db)
            public=self.client.get("/api/v1/home").json()
            self.assertEqual(next(s for s in public["sections"] if s["id"]=="new")["items"][0]["sourceID"],"1")
        with self.assertRaises(ValueError),db:c.ingest(db,"wy","new",[])
        self.assertTrue(c.pool(db,cfg))
        with db:c.rollback(db,1)
        res=self.client.get("/api/v1/home")
        self.assertEqual(self.client.get("/api/v1/home",headers={"If-None-Match":res.headers["etag"]}).status_code,304)
        self.assertGreater(res.json()["revision"],1)

    def test_admin_http(self):
        api=self.client
        self.assertEqual(api.get("/admin").status_code,401)
        api.auth=("admin","test-only")
        self.assertEqual(api.post("/admin/publish").status_code,403)
        api.headers["X-Studio-Request"]="1"
        self.assertEqual(api.get("/admin").status_code,200)
        key=api.post("/admin/add/new").json()
        cfg=c.defaults("new",2);cfg.update(name="夜间",mode="manual")
        self.assertEqual(api.post("/admin/save/"+key,json=cfg).status_code,200)
        self.assertIn("夜间",[x["name"] for x in api.get("/admin/preview").json()])
        self.assertEqual(api.get("/api/v1/home").status_code,503)
        self.assertEqual(api.post("/admin/publish").status_code,200)
        self.assertIn("夜间",[x["name"] for x in api.get("/api/v1/home").json()["sections"]])
        self.assertEqual(api.post("/admin/rollback/999").status_code,404)
        self.assertEqual(api.post("/api/v1/home").status_code,405)

    def test_backup(self):
        directory=Path(self.tmp.name)/"backup"
        backup(self.db,directory)
        cloned=c.connect(next(directory.glob("*.db")))
        self.addCleanup(cloned.close)
        self.assertEqual(len(c.configs(cloned,"active")),12)


if __name__=="__main__":
    unittest.main()
