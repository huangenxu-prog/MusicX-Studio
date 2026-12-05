import os,json,tempfile,unittest
from hashlib import scrypt,sha256
from unittest.mock import patch
from fastapi.testclient import TestClient
from .app import app
from .lx_store import PrivateSourceStore

class SourceWebTests(unittest.TestCase):
    def setUp(self):
        d=tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.path=d.name
        salt=b"test-salt"
        auth=salt.hex()+"."+scrypt(b"test-password",salt=salt,n=16384,r=8,p=1).hex()
        env=patch.dict(os.environ,{"STUDIO_AUTH":auth,"STUDIO_LX_DIR":self.path})
        env.start()
        self.addCleanup(env.stop)
        self.client=TestClient(app)
        self.auth=("admin","test-password")
        self.h={"X-Studio-Request":"1"}
        self.body=b"// inert fixture\n"
        self.fp=sha256(self.body).hexdigest()
        self.url="/admin/sources/stage?name=fixture&platforms=wy,kg"

    def stage(self):
        return self.client.post(self.url,content=self.body,auth=self.auth,headers=self.h)

    def test_inert_and_duplicate(self):
        r=self.stage()
        self.assertEqual(r.status_code,200)
        self.assertEqual(r.json()["requested_platforms"],[])
        self.assertEqual(r.json()["proposed_platforms"],["kg","wy"])
        self.assertFalse(r.json()["enabled"])
        self.assertTrue(PrivateSourceStore(self.path).has_script(self.fp))
        self.assertEqual(self.stage().status_code,409)

    def test_edit_delete(self):
        self.stage()
        p="/admin/sources/draft/"+self.fp
        r=self.client.post(p,json={"name":"changed","platforms":["kw"]},auth=self.auth,headers=self.h)
        self.assertEqual(r.status_code,200)
        self.assertEqual(r.json()["requested_platforms"],[])
        self.assertEqual(r.json()["proposed_platforms"],["kw"])
        self.assertEqual(self.client.post(p+"/delete",auth=self.auth,headers=self.h).status_code,200)
        self.assertFalse(PrivateSourceStore(self.path).has_script(self.fp))

    def test_existing_protected(self):
        s=PrivateSourceStore(self.path)
        s.import_inventory(json.dumps({"imported":[{"name":"old","script":self.body.decode(),"platforms":["wy"]}]}).encode(),retain_scripts=True)
        r=self.client.post("/admin/sources/draft/"+self.fp+"/delete",auth=self.auth,headers=self.h)
        self.assertEqual(r.status_code,409)
        self.assertTrue(s.has_script(self.fp))

    def test_auth_validation(self):
        self.assertEqual(self.client.post(self.url,content=self.body).status_code,401)
        self.assertEqual(self.client.post(self.url,content=self.body,auth=self.auth).status_code,403)
        self.assertEqual(self.client.post(self.url+",mg",content=self.body,auth=self.auth,headers=self.h).status_code,422)
        self.assertEqual(self.client.post(self.url,content=b"x"*1048577,auth=self.auth,headers=self.h).status_code,413)
