import hashlib
import json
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

    def test_hidden_only_collection_excluded(self):
        from .worker import collection_intervals
        with self.db:
            self.db.execute('DELETE FROM section')
            cfg=c.defaults('new',0)
            cfg.update(enabled=False,platforms=['wy'],hours=3)
            self.db.execute('INSERT INTO section VALUES(?,?,?)',('new',c.dump(cfg),c.dump(cfg)))
        self.assertEqual(collection_intervals(self.db),{})
        cfg['enabled']=True
        with self.db:
            self.db.execute('UPDATE section SET draft=?',(c.dump(cfg),))
        self.assertEqual(collection_intervals(self.db),{('wy','new'):3})

    def test_hot_search_last_good(self):
        from . import hot_search as h
        with patch("server.providers.request",side_effect=[
            {"result":{"hots":[{"first":"夜曲"},{"first":"晴天"},{"first":"后来"}]}},
            {"data":{"hotkey":[{"k":"夜曲"},{"k":"十年"},{"k":"海阔天空"}]}}]):
            self.assertEqual(h.refresh(self.db),["夜曲","晴天","十年","后来","海阔天空"])
        self.db.execute("UPDATE hot_search SET attempt=0");self.db.commit()
        with patch("server.providers.request",side_effect=OSError("offline")):
            self.assertEqual(len(h.refresh(self.db)),5)
        self.assertEqual(h.read(self.db)[0],"夜曲")

    def test_home_topics_are_additive_and_idempotent(self):
        from . import home_topics as h
        db=self.db
        before=c.configs(db,"active")
        draft=c.configs(db,"draft")
        self.assertEqual(len(before),12)
        self.assertEqual(len(h.seed(db)),len(h.TOPICS))
        self.assertEqual(h.seed(db),[])
        self.assertEqual([x for x in c.configs(db,"active") if x["id"] in {v["id"] for v in before}],before)
        self.assertEqual([x for x in c.configs(db,"draft") if x["id"] in {v["id"] for v in draft}],draft)
        self.assertEqual(c.defaults("home_classic",99)["count"],24)
        self.assertEqual(c.defaults("home_hot_albums",99)["count"],12)
        self.assertEqual(c.defaults("home_era",99)["count"],6)
        cfg=c.defaults("home_live",99)
        with db:
            c.ingest(db,"wy","home_live",[song("wy","1",title="夜曲 (Live)"),song("wy","2",title="夜曲 (Live)"),song("wy","3",title="后来 (现场)")])
        self.assertEqual([x["title"] for x in c.compose(db,cfg)["items"]],["夜曲 (Live)","后来 (现场)"])
        self.assertTrue(all(pair[0] in ("wy","tx") for pair in c.eligible(cfg)))

    def test_home_topic_live_filters_recorded_versions(self):
        from . import home_topics as h
        item=dict(source="wy",sourceID="123",kind="playlist",title="Live现场")
        with patch("server.home_topics.playlists",return_value=[item]),patch("server.providers.members",return_value=[song("wy","1",title="录音室版"),song("wy","2",title="现场版"),song("wy","3",title="Live 版")]):
            self.assertEqual([x["sourceID"] for x in h.collect("wy","home_live")],["2","3"])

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
            with db:
                db.execute("UPDATE refreshed SET updated=0")
                c.release(db)
            public=self.client.get("/api/v1/home").json()
            self.assertEqual(next(s for s in public["sections"] if s["id"]=="new")["items"][0]["sourceID"],"1")
        with self.assertRaises(ValueError),db:c.ingest(db,"wy","new",[])
        self.assertTrue(c.pool(db,cfg))
        with db:c.rollback(db,1)
        res=self.client.get("/api/v1/home")
        self.assertEqual(self.client.get("/api/v1/home",headers={"If-None-Match":res.headers["etag"]}).status_code,304)
        self.assertGreater(res.json()["revision"],1)

    def test_draft_isolation_order_exclusion_and_schedule(self):
        db=self.db
        def replace(items):
            with db:c.ingest(db,"wy","new",[dict(source="wy",sourceID="c",kind="chart",title="榜",tracks=items)])
        replace([song("wy",str(i),title=str(i)) for i in range(3)])
        cfg=c.defaults("new",0)
        a,b,d=list(c.pool(db,cfg))
        cfg.update(mode="mixed",choices=[dict(id=d,state="pin"),dict(id=a,state="exclude")])
        with db:
            db.execute("UPDATE section SET draft=? WHERE id='new'",(c.dump(cfg),))
            c.release(db)
        def visible():
            body=self.client.get("/api/v1/home").json()["sections"]
            return [x["title"] for x in next(s for s in body if s["id"]=="new")["items"]]
        self.assertEqual(visible(),["0","1","2"])
        with db:c.release(db,manual=True)
        self.assertEqual(visible(),["2","1"])
        replace([song("wy","4",title="4")])
        with db:c.release(db)
        self.assertEqual(visible(),["2","1"])
        with db:
            db.execute("UPDATE refreshed SET updated=0")
            c.release(db)
        self.assertEqual(visible(),["2","4"])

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

    def test_immutable_membership_rollback(self):
        def publish(title):
            with self.db:
                c.ingest(self.db,"wy","hot",[dict(source="wy",sourceID="c",kind="chart",title="榜",tracks=[song("wy",title,title=title)])])
                c.release(self.db,manual=True)
            return self.client.get("/api/v1/home").json()
        def key(feed):
            return next(s for s in feed["sections"] if s["type"]=="charts")["items"][0]["detailID"]
        old=publish("old")
        new=publish("new")
        self.assertNotEqual(key(old),key(new))
        self.assertEqual(self.client.get("/api/v1/items/"+key(old)).json()[0]["title"],"old")
        with self.db:c.rollback(self.db,old["revision"])
        self.assertEqual(key(self.client.get("/api/v1/home").json()),key(old))

    def test_kugou_native_id_and_legacy_hash_alias(self):
        old=dict(song("kg","original-hash"),hash="original-hash")
        new=dict(old,sourceID="12345")
        rid=c.record(self.db,old)
        self.assertEqual(c.record(self.db,new),rid)
        item=c.materialize(self.db,rid,["kg"])
        self.assertEqual((item["sourceID"],item["hash"]),("12345","original-hash"))

    def test_first_playlist_open_fills_once_only_for_published_ids(self):
        with self.db:
            c.ingest(self.db,"wy","playlists",[dict(source="wy",kind="playlist",sourceID="1",title="合辑",artist="")])
            c.release(self.db,manual=True)
        feed=self.client.get("/api/v1/home").json()
        rid=next(x for x in feed["sections"] if x["type"]=="playlists")["items"][0]["id"]
        with patch("server.detail.members", return_value=[song("wy","1")]) as upstream:
            self.assertEqual(self.client.get("/api/v1/items/"+"a"*32).status_code,404)
            for _ in range(2):
                self.assertEqual(self.client.get("/api/v1/items/"+rid).json()[0]["sourceID"],"1")
            self.assertEqual(upstream.call_count,1)

    def test_playback_resolution(self):
        from .playback import Resolver, authorized_url
        row=dict(id=123,code=200,fee=8,freeTrialInfo=None,url="http://m701.music.126.net/test.mp3",size=100,time=200,br=128000,expi=1200)
        payload={"code":200,"data":[row]}
        self.assertEqual(authorized_url(payload,"123")["url"],"https://m701.music.126.net/test.mp3")
        for change in [dict(fee=1),dict(code=-110),dict(freeTrialInfo={}),dict(url="https://example.com/test.mp3"),dict(id=456),dict(expi=0)]:
            self.assertIsNone(authorized_url({"code":200,"data":[dict(row,**change)]},"123"))
        calls=[]
        engine=Resolver(request=lambda key:(calls.append(key) or payload),verify=lambda result:True)
        with self.db:c.record(self.db,song("wy","123"))
        with patch("server.app.resolver",engine):
            self.assertEqual(self.client.get("/api/v1/playback/wy/999").status_code,404)
            self.assertEqual(self.client.get("/api/v1/playback/wy/abc").status_code,422)
            for _ in range(2):
                result=self.client.get("/api/v1/playback/wy/123")
                self.assertEqual(result.status_code,200)
                self.assertEqual(result.headers["cache-control"],"no-store")
            self.assertEqual(calls,["999","123"])

    def test_production_metadata_and_platform_playback(self):
        from .providers import wy_song, song_metadata
        from .lx_ipc import track_info
        from .engine_contract import Result, Status
        from .studio_playback import resolve_configured_track
        entry=wy_song(dict(id=123,name="Fixture",duration=120000,lMusic=dict(bitrate=128000,size=100)))
        self.assertEqual(entry["qualitys"],{"128k":{"sizeStr":"100"}})
        info=track_info("123",entry)
        self.assertEqual(info["interval"],120)
        self.assertEqual(info["types"],{"128k":{"size":"100"}})
        self.assertEqual(song_metadata("tx",dict(songmid="abc",songid=42,strMediaMid="m",size128=123))["songId"],42)
        with self.db:
            for platform in ("tx","kw","kg"):
                c.record(self.db,song(platform,"123"))
        with patch.dict(os.environ,STUDIO_LX_PLAYBACK="0"):
            self.assertEqual(resolve_configured_track("tx","123","128k").status,Status.NO_MATCH)
            self.assertEqual(self.client.get("/api/v1/playback/tx/123").status_code,404)
        with patch.dict(os.environ,STUDIO_LX_PLAYBACK="1"), patch("server.studio_playback.resolve_local",return_value={"url":"https://audio.example.com/test.mp3","quality":"128k","expires_in":30}) as ipc:
            item={"source":"tx","sourceID":"123","title":"Fixture","artist":"Artist","songId":42,"strMediaMid":"media","unrelated":"discard"}
            self.assertEqual(resolve_configured_track("tx","123","128k",item).status,Status.OK)
            self.assertEqual(ipc.call_args.kwargs["platform"],"tx")
            self.assertEqual(ipc.call_args.args[1]["songId"],42)
            self.assertNotIn("unrelated",ipc.call_args.args[1])
            self.assertEqual(resolve_configured_track("tx","124","128k",item).status,Status.NO_MATCH)
            with patch("server.studio_playback.resolve_local",return_value={"url":"http://audio.example.com/test.flac","quality":"flac","expires_in":0}):
                self.assertEqual(resolve_configured_track("tx","123","flac",item).status,Status.OK)
        good=Result(Status.OK,"https://audio.example.com/test.mp3","128k",60)
        with patch("server.app.resolve_configured_track",return_value=good) as backend:
            for platform in ("tx","kw","kg"):
                response=self.client.get("/api/v1/playback/"+platform+"/123")
                self.assertEqual(response.status_code,200)
                self.assertEqual(response.json()["resolved_source"],platform)
                self.assertEqual(response.json()["quality"],"128k")
                self.assertEqual(response.headers["cache-control"],"no-store")
            self.assertEqual(backend.call_count,3)
            with patch("server.app.lookup_track",side_effect=AssertionError("unexpected lookup")):
                self.assertEqual(self.client.get("/api/v1/playback/tx/999",params={"title":"Outside catalog","artist":"Fixture","song_number":42,"media_mid":"media"}).status_code,200)
                item=backend.call_args.args[3]
                self.assertEqual(item["sourceID"],"999")
                self.assertEqual(item["songId"],42)
                self.assertEqual(item["strMediaMid"],"media")
                self.assertEqual(self.client.get("/api/v1/playback/kg/999",params={"title":"Fixture","track_hash":"real-hash"}).status_code,200)
                self.assertEqual(backend.call_args.args[3]["hash"],"real-hash")
            self.assertEqual(self.client.get("/api/v1/playback/tx/123?quality=bogus").status_code,422)
            fallback=self.client.get("/api/v1/playback/tx/123?quality=flac")
            self.assertEqual(fallback.status_code,200)
            self.assertEqual(fallback.json()["quality"],"128k")
        with patch("server.app.resolve_configured_track",return_value=Result(Status.DENIED)):
            self.assertEqual(self.client.get("/api/v1/playback/kg/123").status_code,404)

    def test_netease_configured_engine_uses_client_metadata(self):
        with patch.dict(os.environ,STUDIO_LX_PLAYBACK="1"), patch("server.app.lookup_track",side_effect=AssertionError("unexpected detail query")), patch("server.lx_ipc.resolve_local",return_value=None) as lx, patch("server.app.resolver") as native:
            result=self.client.get("/api/v1/playback/wy/999",params={"title":"Fixture","artist":"Singer","duration":201})
            self.assertEqual(result.status_code,404)
            self.assertEqual(lx.call_args.args[0],"999")
            self.assertEqual(lx.call_args.args[1]["sourceID"],"999")
            native.resolve.assert_not_called()

    def test_netease_configured_quality_and_cdn(self):
        answer={"url":"http://audio.example.com/fixture.flac","track_id":"999","resolved_source":"wy","quality":"flac","expires_in":0}
        with patch.dict(os.environ,STUDIO_LX_PLAYBACK="1"), patch("server.lx_ipc.resolve_local",return_value=answer) as lx:
            response=self.client.get("/api/v1/playback/wy/999",params={"title":"Fixture","quality":"flac"})
            self.assertEqual(response.status_code,200)
            self.assertEqual(response.json(),answer)
            self.assertEqual(lx.call_args.kwargs["quality"],"flac")
            self.assertEqual(self.client.get("/api/v1/playback/wy/999?quality=invalid").status_code,422)

    def test_on_demand_metadata(self):
        from .studio_playback import lookup_track
        with patch("server.providers.request",return_value={"songs":[{"id":999,"name":"Fixture"}]}):
            self.assertEqual(lookup_track("wy","999")["sourceID"],"999")
        with patch("server.providers.request",side_effect=AssertionError("unexpected metadata request")), patch("server.providers.qq_catalog",side_effect=AssertionError("unexpected metadata request")):
            for platform in ("tx","kw","kg"):
                self.assertIsNone(lookup_track(platform,"999"))

    def test_kuwo_client_metadata(self):
        from .engine_contract import Result, Status
        from .lx_metadata_integration import enrich
        good=Result(Status.OK,"https://audio.example.com/test.mp3","128k",30)
        with patch("server.app.resolve_configured_track",return_value=good) as backend, patch("server.app.lookup_track",side_effect=AssertionError("unexpected lookup")):
            result=self.client.get("/api/v1/playback/kw/447197599",params={"title":"Fixture","artist":"Singer","album":"Album","album_id":"42","duration":201})
            self.assertEqual(result.status_code,200)
            item=backend.call_args.args[3]
            self.assertEqual(item["sourceID"],"447197599")
            info,_=enrich("kw","447197599",item,None)
            self.assertEqual(info["songmid"],"447197599")
            self.assertEqual(info["name"],"Fixture")
            self.assertEqual(info["singer"],"Singer")
            self.assertEqual(info["interval"],"03:21")
            self.assertEqual(info["albumId"],"42")
        with patch("server.app.resolve_configured_track",return_value=Result(Status.DENIED)):
            self.assertEqual(self.client.get("/api/v1/playback/kw/447197599",params={"title":"Fixture"}).status_code,404)

    def test_engine_dispatch(self):
        from .engine_contract import Dispatcher, Track, Result, Status
        from types import SimpleNamespace
        calls=[]
        def engine(name,result):
            return SimpleNamespace(name=name,resolve=lambda track:(calls.append(name) or result))
        track=Track("wy","123")
        good=Result(Status.OK,"https://audio.example.com/test.mp3","128k",60)
        dispatcher=Dispatcher([engine("lx",Result(Status.NO_MATCH)),engine("native",good)])
        self.assertEqual(dispatcher.resolve(track),good)
        self.assertEqual(calls,["lx","native"])
        self.assertNotIn("https://",str(dispatcher.report()))
        self.assertEqual(dispatcher.report()[0]["statuses"],{"no_match":1})
        calls.clear()
        denied=Dispatcher([engine("lx",Result(Status.DENIED)),engine("native",good)])
        self.assertEqual(denied.resolve(track).status,Status.DENIED)
        self.assertEqual(calls,["lx"])
        http_good=Result(Status.OK,"http://audio.example.com/test","128k",0)
        self.assertEqual(Dispatcher([engine("lx",http_good)]).resolve(track),http_good)
        for url in ["ftp://audio.example.com/test","http://audio.example.com:443/test","http://127.0.0.1/test","https://127.0.0.1/test","https://cloud.internal/test","https://user@audio.example.com/test"]:
            bad=Dispatcher([engine("lx",Result(Status.OK,url,"128k",60))])
            self.assertEqual(bad.resolve(track).status,Status.NO_MATCH)
            self.assertEqual(bad.report()[0]["statuses"],{"error":1})
        wrong=Dispatcher([engine("lx",Result(Status.OK,good.url,"320k",60))])
        self.assertEqual(wrong.resolve(track).status,Status.NO_MATCH)
        self.assertEqual(wrong.report()[0]["statuses"],{"error":1})

    def test_lx_inventory(self):
        import json
        from .lx_inventory import inspect_backup
        row={"name":"Fixture","script":"/* test fixture */","approved":True,"platforms":["wy","wy","tx"]}
        raw=json.dumps({"imported":[row,dict(row,name="Duplicate")],
                        "bundledPlatforms":{"builtin-fish":["kw"],"builtin-xinghai":[]}}).encode()
        inv=inspect_backup(raw)
        self.assertEqual(len(inv.imported),1)
        self.assertEqual(inv.duplicates,1)
        self.assertEqual(inv.imported[0]["requested_platforms"],["tx","wy"])
        self.assertFalse(inv.imported[0]["enabled"])
        self.assertNotIn("script",inv.imported[0])
        self.assertEqual(len(inv.builtin_preferences),2)
        self.assertTrue(all(x["script_required"] for x in inv.builtin_preferences))
        with self.assertRaises(ValueError):
            inspect_backup(b'{"imported":[{"name":"x","script":""}]}')
        with self.assertRaises(ValueError):
            inspect_backup(b'{"imported":[],"bundledPlatforms":{"unknown":[]}}')

    def test_lx_private_inventory_store(self):
        import json
        import stat
        from .lx_store import PrivateSourceStore
        directory=Path(self.tmp.name)/"private-lx"
        raw=json.dumps({"imported":[{"name":"Fixture","script":"/* synthetic fixture */","platforms":["wy"],"approved":True}],
                        "bundledPlatforms":{"builtin-fish":["kw"]}}).encode()
        store=PrivateSourceStore(directory)
        first=store.import_inventory(raw)
        self.assertEqual(len(first["imported"]),1)
        self.assertFalse(first["imported"][0]["enabled"])
        self.assertEqual(PrivateSourceStore(directory).import_inventory(raw),first)
        self.assertEqual(stat.S_IMODE(directory.stat().st_mode),0o700)
        self.assertEqual(stat.S_IMODE(store.path.stat().st_mode),0o600)
        self.assertNotIn(b"synthetic fixture",store.path.read_bytes())
        with self.assertRaises(ValueError):
            store.import_inventory(b'{"imported":[{"name":"bad","script":""}]}')
        self.assertEqual(store.list_inventory(),first)
        directory.chmod(0o755)
        with self.assertRaises(PermissionError):
            PrivateSourceStore(directory)

    def test_lx_private_script_retention(self):
        import json
        import hashlib
        from .lx_store import PrivateSourceStore
        directory=Path(self.tmp.name)/"lx-script"
        script="/* synthetic fixture only */"
        raw=json.dumps({"imported":[{"name":"Fixture","script":script,"platforms":["wy"],"approved":True}]}).encode()
        store=PrivateSourceStore(directory)
        digest=hashlib.sha256(script.encode()).hexdigest()
        store.import_inventory(raw)
        self.assertFalse(store.has_script(digest))
        first=store.import_inventory(raw,retain_scripts=True)
        self.assertTrue(PrivateSourceStore(directory).has_script(digest))
        self.assertEqual(store.import_inventory(raw,retain_scripts=True),first)
        self.assertNotIn(script,json.dumps(first))
        self.assertFalse(first["imported"][0]["enabled"])
        self.assertFalse(store.has_script("missing"))
        db=store._connect()
        try:
            with db:
                db.execute("UPDATE script SET body=? WHERE fingerprint=?",(b"corrupt fixture",digest))
        finally:
            db.close()
        self.assertFalse(store.has_script(digest))

    def test_lx_network_policy(self):
        from .lx_network_policy import Endpoint, authorize, public_addresses, allowed_response, MAX_RESPONSE_BYTES
        endpoints=[Endpoint("metadata.example.com","/resolve",("GET","POST"))]
        self.assertTrue(authorize("https://metadata.example.com/resolve?id=42","GET",endpoints))
        self.assertTrue(authorize("https://metadata.example.com/resolve","POST",endpoints))
        for url in ("http://metadata.example.com/resolve","https://metadata.example.com:444/resolve",
                    "https://metadata.example.com.evil.example/resolve","https://metadata.example.com@evil.example/resolve",
                    "https://metadata.example.com/other","https://metadata.example.com/%72esolve",
                    "https://metadata.example.com/resolve#x","https://127.0.0.1/resolve",
                    "https://169.254.169.254/resolve"):
            self.assertFalse(authorize(url,"GET",endpoints))
        self.assertFalse(authorize("https://metadata.example.com/resolve","DELETE",endpoints))
        for host in ("127.0.0.1","cloud.internal","localhost","169.254.169.254"):
            with self.assertRaises(ValueError):
                Endpoint(host,"/resolve")
        self.assertTrue(public_addresses(["1.1.1.1","2606:4700:4700::1111"]))
        for addr in ("127.0.0.1","10.0.0.1","169.254.169.254","::1","::ffff:127.0.0.1","224.0.0.1","100.64.0.1"):
            self.assertFalse(public_addresses(["1.1.1.1",addr]))
        self.assertFalse(public_addresses([]))
        self.assertTrue(allowed_response("GET",200,"application/json; charset=utf-8",100))
        self.assertTrue(allowed_response("POST",200,"application/problem+json",None))
        for status,mime,size in [(302,"application/json",100),(206,"application/json",2),
                                 (200,"audio/mpeg",2),(200,"application/octet-stream",2),
                                 (200,"application/json",MAX_RESPONSE_BYTES+1)]:
            self.assertFalse(allowed_response("GET",status,mime,size))
        self.assertTrue(allowed_response("HEAD",200,"audio/mpeg",1000000))

    def test_backup(self):
        directory=Path(self.tmp.name)/"backup"
        backup(self.db,directory)
        cloned=c.connect(next(directory.glob("*.db")))
        self.addCleanup(cloned.close)
        self.assertEqual(len(c.configs(cloned,"active")),12)


if __name__=="__main__":
    unittest.main()


class StudioContentArchitectureTest(unittest.TestCase):
    def test_complete_playlist_pagination_and_repeat_guard(self):
        from .studio_content import pages
        rows=[{"sourceID":str(i)} for i in range(125)]
        self.assertEqual(pages(lambda offset,page:(rows[offset:offset+50],125,None),lambda x:x,50),rows)
        with self.assertRaises(ValueError):
            pages(lambda offset,page:(rows[:50],125,True),lambda x:x,50)
        with self.assertRaises(ValueError):
            pages(lambda offset,page:(rows[:50] if offset==0 else [],125,None),lambda x:x,50)

    def test_netease_full_order_and_metadata(self):
        from .studio_content import full_playlist
        def song(i):return {"id":i,"name":"Song "+str(i),"ar":[{"name":"Artist"}],"al":{"id":7,"name":"Album"}}
        with patch("server.providers.request",side_effect=[
            {"playlist":{"trackCount":3,"trackIds":[{"id":3},{"id":1},{"id":2}],"tracks":[song(1)]}},
            {"songs":[song(2),song(3)]}
        ]):
            self.assertEqual([x["sourceID"] for x in full_playlist("wy","123")],["3","1","2"])

    def test_qq_metadata_preserved(self):
        from .studio_content import qq_song
        result=qq_song({"mid":"mid","id":42,"title":"Track","singer":[{"name":"Artist"}],
                         "file":{"media_mid":"real-media"},"album":{"mid":"album","name":"Record"}})
        self.assertEqual((result["songId"],result["strMediaMid"]),(42,"real-media"))

    def test_content_snapshot_stale_fallback(self):
        from .studio_content import content
        with tempfile.TemporaryDirectory() as tmp,patch.dict(os.environ,STUDIO_DB=tmp+"/db"):
            result=[song("wy","1")]
            with patch("server.studio_content.query",return_value=result):
                self.assertEqual(content("genre","all","","轻音乐",1,50),result)
            with patch("server.studio_content.query",side_effect=ValueError("upstream unavailable")):
                self.assertEqual(content("genre","all","","轻音乐",1,50,True),result)

    def test_qq_search_preserves_native_playback_fields(self):
        from .studio_content import search,playlist_search
        row={"mid":"mid","id":42,"title":"Track","singer":[{"name":"Artist"}],"file":{"media_mid":"media"}}
        with patch("server.providers.qq_catalog",return_value={"body":{"song":{"list":[row]}}}):
            rows=search("tx","Track",1,30)
            self.assertEqual((rows[0]["songId"],rows[0]["strMediaMid"]),(42,"media"))
        with patch("server.providers.qq_catalog",return_value={"body":{"songlist":{"list":[{"dissid":123,"dissname":"List","songnum":300}]}}}):
            self.assertEqual(playlist_search("tx","List",10)[0]["trackCount"],300)


class OfficialMetadataGatewayTest(unittest.TestCase):
    def test_normalize_identity(self):
        from .official_metadata import song
        raw={"name":"Fixture","singer":"Artist","interval":"03:15","isLocal":False,
             "meta":{"source":"tx","musicId":"mid","songId":42,"strMediaMid":"media","albumMid":"album",
                     "albumId":7,"qualitys":{"128k":{"sizeStr":"3 MB"}}}}
        item=song("tx",raw)
        self.assertEqual((item["sourceID"],item["songId"],item["strMediaMid"],item["duration"]),("mid",42,"media",195))
        with self.assertRaises(ValueError):song("wy",raw)

    def test_official_routing_and_legacy_kg_id(self):
        from .studio_content import query,official_enabled
        with patch.dict(os.environ,STUDIO_OFFICIAL_METADATA="1"):
            with patch("server.official_metadata.full_playlist",return_value=[]) as f:
                query("playlist","kg","123","",1,50)
                f.assert_called_once_with("kg","id_123")
            self.assertFalse(official_enabled("daily",""))
            self.assertFalse(official_enabled("album-search","Album"))
            self.assertFalse(official_enabled("playlists",""))
            with patch("server.official_metadata.search",return_value=[]) as f:
                query("search","tx","","hello",1,10)
                f.assert_called_once_with("tx","hello",1,10)

    def test_official_search_rejects_malformed_response_and_preserves_valid_rows(self):
        from .official_metadata import search
        good={"name":"Track","singer":"Artist","isLocal":False,
              "meta":{"source":"kg","musicId":"id_1","hash":"hash"}}
        with patch("server.official_metadata.request",return_value={"list":[good,{}]}):
            with self.assertRaises(KeyError):
                search("kg","Track",1,30)
        with patch("server.official_metadata.request",return_value={"list":[good]}):
            self.assertEqual([x["sourceID"] for x in search("kg","Track",1,30)],["id_1"])

    def test_kugou_official_search_does_not_switch_metadata_adapter(self):
        from .studio_content import query
        with patch.dict(os.environ,STUDIO_OFFICIAL_METADATA="1"), \
             patch("server.official_metadata.search",return_value=[]) as official, \
             patch("server.studio_content.search") as fallback:
            self.assertEqual(query("search","kg","","夜曲",1,50),[])
            official.assert_called_once_with("kg","夜曲",1,50)
            fallback.assert_not_called()
            official.side_effect=ValueError("fixture upstream unavailable")
            with self.assertRaises(ValueError):
                query("search","kg","","夜曲",1,50)
            fallback.assert_not_called()

    def test_malformed_official_search_preserves_last_good_cache(self):
        from .studio_content import content
        good={"name":"Track","singer":"Artist","isLocal":False,
              "meta":{"source":"kg","musicId":"id_1","hash":"hash"}}
        with tempfile.TemporaryDirectory() as tmp,patch.dict(os.environ,STUDIO_DB=tmp+"/db",STUDIO_OFFICIAL_METADATA="1"):
            with patch("server.official_metadata.request",return_value={"list":[good]}):
                saved=content("search","kg","","fixture",1,30)
            self.assertEqual([x["sourceID"] for x in saved],["id_1"])
            with patch("server.official_metadata.request",return_value={"list":[good,{}]}):
                self.assertEqual(content("search","kg","","fixture",1,30,True),saved)
                with self.assertRaises(KeyError):
                    content("search","kg","","uncached",1,30,True)

    def test_official_rejects_incomplete_collection(self):
        from .official_metadata import full_playlist
        row={"name":"Track","singer":"Artist","isLocal":False,"meta":{"source":"wy","musicId":"1"}}
        with patch("server.official_metadata.request",return_value={"list":[row],"total":2}):
            with self.assertRaises(ValueError):full_playlist("wy","123")

    def test_official_cache_isolated(self):
        from .studio_content import content
        with tempfile.TemporaryDirectory() as tmp,patch.dict(os.environ,STUDIO_DB=tmp+"/db",STUDIO_OFFICIAL_METADATA="0"):
            with patch("server.studio_content.query",return_value=[song("wy","1")]):
                content("search","wy","","test",1,10)
            with patch.dict(os.environ,STUDIO_OFFICIAL_METADATA="1"),patch("server.studio_content.query",return_value=[song("wy","2")]) as f:
                self.assertEqual(content("search","wy","","test",1,10)[0]["sourceID"],"2")
                f.assert_called_once()


class OfficialMediaTest(unittest.TestCase):
    def test_track_identity_and_duration(self):
        from .official_media import track
        from fastapi import HTTPException
        item=track("tx","mid","Track","Artist","Album","123","album",42,"media","",195)
        self.assertEqual(item["interval"],"03:15")
        self.assertEqual(item["meta"]["songId"],42)
        self.assertEqual(item["meta"]["strMediaMid"],"media")
        with self.assertRaises(HTTPException):
            track("wy","../bad","Track","","","","",0,"","",0)

    def test_media_normalization_and_cache(self):
        from .official_media import media_result,track,CACHE
        from fastapi import HTTPException
        info=track("kw","123","Track","Artist","","","",0,"","",0)
        CACHE.clear()
        try:
            with patch("server.official_metadata.request",return_value={"url":"https://example.com/cover.png"}) as f:
                self.assertEqual(media_result("artwork","kw",info),{"url":"https://example.com/cover.png"})
                media_result("artwork","kw",info)
                f.assert_called_once()
            with patch("server.official_metadata.request",return_value={"info":{"lyric":"[00:01.00]Fixture","tlyric":None}}):
                self.assertEqual(media_result("lyrics","kw",info)["lyric"],"[00:01.00]Fixture")
            CACHE.clear()
            with patch("server.official_metadata.request",return_value={"url":"file:///etc/passwd"}):
                with self.assertRaises(HTTPException):media_result("artwork","kw",info)
            self.assertFalse(CACHE)
        finally:
            CACHE.clear()


class AlbumCatalogTest(unittest.TestCase):
    def test_album_route_opt_in(self):
        from .studio_content import query
        with patch.dict(os.environ, STUDIO_OFFICIAL_METADATA="1", STUDIO_ALBUM_CATALOG="1"):
            with patch("server.album_catalog.search",return_value=[]) as f:
                query("album-search","kw","","1989",1,50)
                f.assert_called_once_with("kw","1989",1,50)

    def test_album_catalog_preserves_kugou_identity(self):
        from .album_catalog import search
        from types import SimpleNamespace
        row={"source":"kg","sourceID":"123","title":"Track","artist":"Artist","album":"Album","albumID":"456","hash":"a"*32}
        with patch("server.album_catalog.subprocess.run",return_value=SimpleNamespace(stdout=json.dumps([row]).encode())):
            self.assertEqual(search("kg","Album",1,10),[row])
        row["sourceID"]="a"*32
        with patch("server.album_catalog.subprocess.run",return_value=SimpleNamespace(stdout=json.dumps([row]).encode())):
            with self.assertRaises(ValueError):search("kg","Album",1,10)


class SwiftMetadataContractTest(unittest.TestCase):
    def test_qq_numeric_string_song_id_normalized(self):
        from .official_metadata import song
        for value,expected in (("42",42),(42,42),("bad",None),("",None),(True,None)):
            row={"name":"Track","singer":"Artist","isLocal":False,"meta":{"source":"tx","musicId":"mid","songId":value,"albumId":123,"strMediaMid":"media","albumMid":"album"}}
            result=song("tx",row)
            self.assertEqual(result.get("songId"),expected)
            self.assertEqual(result["albumID"],"123")
            self.assertEqual(result["sourceID"],"mid")
            self.assertIsInstance(result["title"],str)
            self.assertIsInstance(result["artist"],str)
