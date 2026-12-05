from contextlib import contextmanager
from hashlib import scrypt, sha256
from hmac import compare_digest
import json
import os
import re
from pathlib import Path
from typing import Literal
from uuid import uuid4

from fastapi import Depends, FastAPI, HTTPException, Request, Response
from fastapi.responses import FileResponse
from fastapi.security import HTTPBasic, HTTPBasicCredentials
from pydantic import BaseModel, Field

from . import catalog as cat
from . import detail as membership_cache
from .playback import resolver

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
from .official_media import router as official_media_router
app.include_router(official_media_router)
basic = HTTPBasic()
files = Path(__file__).parent


@contextmanager
def database(write=False):
    db=cat.connect()
    try:
        db.execute("BEGIN IMMEDIATE" if write else "BEGIN")
        yield db
        db.commit()
    finally:
        db.close()


def admin(req:Request, cred:HTTPBasicCredentials=Depends(basic)):
    try:
        salt,hashed=os.environ["STUDIO_AUTH"].split(".")
        got=scrypt(cred.password.encode(),salt=bytes.fromhex(salt),n=16384,r=8,p=1).hex()
    except (KeyError,ValueError):
        raise HTTPException(503,"管理认证尚未配置")
    if not compare_digest(got,hashed) or cred.username!="admin":
        raise HTTPException(401,"认证失败",headers={"WWW-Authenticate":'Basic realm="MusicX Studio"'})
    if req.method=="POST" and req.headers.get("x-studio-request")!="1":
        raise HTTPException(403,"请求校验失败")


@app.middleware("http")
async def headers(req,call):
    from time import monotonic
    started=monotonic()
    res=await call(req)
    if req.url.path.startswith("/api/v1/playback/"):
        import logging
        logging.getLogger("uvicorn.error").info("PLAYBACK_HTTP status=%d elapsed_ms=%d",res.status_code,round((monotonic()-started)*1000))
    res.headers["X-Content-Type-Options"]="nosniff"
    res.headers["Referrer-Policy"]="no-referrer"
    if req.url.path.startswith("/admin"):
        res.headers["Cache-Control"]="no-store"
        res.headers["Content-Security-Policy"]="default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"
    return res


def distinct_artist_sections(raw):
    sections=json.loads(raw)
    changed=False
    for section in sections:
        if section.get("type")!="artists":continue
        seen=set(); items=[]
        for item in section["items"]:
            key=cat.norm(item.get("title"))
            if key and key in seen:
                changed=True
                continue
            if key:seen.add(key)
            items.append(item)
        section["items"]=items
    return cat.dump(sections) if changed else raw


@app.get("/api/v1/home")
def home(req:Request):
    with database() as db:
        row=db.execute("SELECT id,body,config FROM release ORDER BY id DESC LIMIT 1").fetchone()
        from .hot_search import read as hot_words
        hot=hot_words(db)
    if not row:
        raise HTTPException(503,"尚无已发布内容")
    body=distinct_artist_sections(row[1])
    token="studio-"+str(row[0])+"-"+sha256((body+cat.dump(hot)).encode()).hexdigest()[:20]
    etag='"'+token+'"'
    empty=not any(c["enabled"] for c in json.loads(row[2]))
    headers={"ETag":etag,"Cache-Control":"no-cache"}
    if req.headers.get("if-none-match")==etag:
        return Response(status_code=304,headers=headers)
    prefix=cat.dump(dict(schema=1,revision=row[0],cacheTag=token,intentionallyEmpty=empty,hotSearch=hot))
    return Response(prefix[:-1]+',"sections":'+body+'}',media_type="application/json",headers=headers)


@app.get("/api/v1/items/{rid}")
def detail(rid:str):
    if len(rid) not in (32,64):
        raise HTTPException(404)
    with database() as db:
        row=db.execute("SELECT body FROM membership WHERE id=?" if len(rid)==64 else
                       "SELECT body FROM detail WHERE id=?",(rid,)).fetchone()
    raw=row[0] if row else None
    if not raw and len(rid)==32:
        # Only published, server-owned IDs may initiate a bounded metadata lookup.
        db=cat.connect()
        try:
            item=membership_cache.published_item(db,rid)
            if item:
                raw=membership_cache.fill(db,item)
                if not raw:
                    raise HTTPException(503,"曲目暂未就绪",headers={"Retry-After":"120"})
        finally:
            db.close()
    if not raw:
        raise HTTPException(404,"曲目不存在")
    return Response(raw,media_type="application/json",headers={"Cache-Control":"public,max-age=600"})


# Versioned metadata-only gateway. The audio URL resolver is unchanged.
@app.get("/api/v1/content")
def studio_content(operation: Literal["playlist","search","album-search","playlists","genre","scene","chart","daily"],
                   platform: Literal["wy","tx","kg","kw","all"]="all",
                   identity: str="", keyword: str="", page: int=1, limit: int=50, refresh: bool=False):
    from .studio_content import content
    if not 1<=page<=100 or not 1<=limit<=100 or len(keyword)>128 or len(identity)>128:
        raise HTTPException(422,"无效内容请求")
    if operation in ("playlist","search","album-search") and platform=="all":
        raise HTTPException(422,"缺少平台")
    if operation in ("search","album-search","genre","scene") and not keyword.strip():
        raise HTTPException(422,"缺少关键词")
    try:
        rows=content(operation,platform,identity,keyword.strip(),page,limit,refresh)
        return Response(cat.dump(rows),media_type="application/json",headers={"Cache-Control":"no-cache"})
    except (OSError,ValueError,KeyError,TypeError):
        raise HTTPException(503,"内容暂不可用",headers={"Retry-After":"5"})


@app.get("/admin",dependencies=[Depends(admin)])
def editor():
    return FileResponse(files/"admin.html")


@app.get("/admin/ui.js",dependencies=[Depends(admin)])
def script():
    return FileResponse(files/"admin.js",media_type="application/javascript")


@app.get("/admin/state",dependencies=[Depends(admin)])
def state():
    with database() as db:
        return dict(sections=cat.configs(db,"draft"),types={k:v[0] for k,v in cat.TYPES.items()},
                    versions=[dict(r) for r in db.execute("SELECT id,created FROM release ORDER BY id DESC LIMIT 32")],
                    health=[dict(r) for r in db.execute("SELECT * FROM health ORDER BY platform,feed")])


def section(db,key):
    row=db.execute("SELECT draft FROM section WHERE id=?",(key,)).fetchone()
    if not row:
        raise HTTPException(404,"栏目不存在")
    return json.loads(row[0])


@app.get("/admin/pool/{key}",dependencies=[Depends(admin)])
def candidates(key:str):
    with database() as db:
        c=section(db,key)
        ids=dict.fromkeys([x["id"] for x in c["choices"]]+list(cat.pool(db,c)))
        result=[]
        for rid in ids:
            item=cat.materialize(db,rid,c["platforms"] or cat.PLATFORMS)
            if item:
                entry={k:item.get(k) for k in ["id","title","artist","kind","source"]}
                entry["platforms"]=[r[0] for r in db.execute("SELECT platform FROM variant WHERE rid=? ORDER BY platform",(rid,))]
                result.append(entry)
        return result


class Choice(BaseModel):
    id:str=Field(pattern=r"^[a-f0-9]{32}$")
    state:Literal["select","pin","lock","exclude"]


class Draft(BaseModel):
    name:str=Field(min_length=1,max_length=64)
    position:int=Field(ge=0,le=999)
    count:int=Field(ge=1,le=50)
    hours:int=Field(ge=1,le=720)
    platforms:list[Literal["wy","tx","kw","kg"]]=Field(max_length=4)
    mode:Literal["auto","mixed","manual"]
    enabled:bool
    choices:list[Choice]=Field(max_length=2000)


@app.post("/admin/save/{key}",dependencies=[Depends(admin)])
def save(key:str,draft:Draft):
    with database(True) as db:
        c=section(db,key)
        data=draft.model_dump()
        ids=[x["id"] for x in data["choices"]]
        if len(ids)!=len(set(ids)) or not data["name"].strip():
            raise HTTPException(422,"重复选择或空名称")
        for rid in ids:
            if not db.execute("SELECT 1 FROM resource WHERE id=? AND kind=?",(rid,cat.TYPES[c["type"]][2])).fetchone():
                raise HTTPException(422,"资源类型不符")
        protected=sum(x["state"] in ("pin","lock") for x in data["choices"]) if data["mode"]!="auto" else 0
        if protected>data["count"]:
            raise HTTPException(422,"展示数量小于置顶和锁定条数")
        c.update(data)
        db.execute("UPDATE section SET draft=? WHERE id=?",(cat.dump(c),key))
    return True


@app.post("/admin/add/{kind}",dependencies=[Depends(admin)])
def create(kind:str):
    if kind not in cat.TYPES:
        raise HTTPException(422,"未知类型")
    with database(True) as db:
        count=db.execute("SELECT count(*) FROM section").fetchone()[0]
        if count>=32:
            raise HTTPException(422,"栏目已满")
        c=cat.defaults(kind,count)
        c["id"]=uuid4().hex
        db.execute("INSERT INTO section(id,draft) VALUES(?,?)",(c["id"],cat.dump(c)))
    return c["id"]


@app.get("/admin/preview",dependencies=[Depends(admin)])
def preview():
    with database() as db:
        return cat.snapshot(db,cat.configs(db,"draft"))


@app.post("/admin/publish",dependencies=[Depends(admin)])
def publish():
    with database(True) as db:
        cat.release(db,manual=True)
    return True


@app.post("/admin/rollback/{rid}",dependencies=[Depends(admin)])
def revert(rid:int):
    with database(True) as db:
        try:
            cat.rollback(db,rid)
        except ValueError:
            raise HTTPException(404,"找不到版本")
    return True


@app.get("/api/v1/playback/wy/{song_id}")
def playback(song_id: str, title: str = "", artist: str = "", album: str = "", album_id: str = "", duration: float = 0, quality: str = "128k"):
    if quality not in QUALITIES:
        raise HTTPException(422,"无效音质")
    if not re.fullmatch(r"[1-9][0-9]{0,18}", song_id):
        raise HTTPException(422,"无效歌曲 ID")
    with database() as db:
        known = db.execute("SELECT payload FROM variant WHERE platform='wy' AND kind='song' AND original=?", (song_id,)).fetchone()
    try:
        result = None
        if os.environ.get("STUDIO_LX_PLAYBACK") == "1":
            from .lx_ipc import resolve_local
            supplied = client_track("wy",song_id,title,artist,album,album_id,duration)
            item = json.loads(known[0]) if known else supplied
            if known and supplied:
                for key,value in supplied.items():
                    if value not in (None,"",0) and not item.get(key):
                        item[key] = value
            if item:
                result = resolve_local(song_id,item,path=os.environ.get("STUDIO_LX_SOCKET","/run/musicxstudio-lx/resolve.sock"),quality=quality)
                if result and not valid_result(Result(Status.OK,result.get("url"),result.get("quality"),result.get("expires_in",0))):
                    result = None
        else:
            result = resolver.resolve(song_id)
    except (OSError, ValueError, TypeError, AttributeError):
        raise HTTPException(503,"解析暂不可用",headers={"Retry-After":"5"})
    if not result:
        raise HTTPException(404,"当前没有授权播放地址")
    return Response(cat.dump(result),media_type="application/json",headers={"Cache-Control":"no-store"})


# Unified direct-CDN contract for other platforms. Legacy NetEase route above
# keeps the public endpoint and delegates playback resolution to LX.
from .studio_playback import resolve_configured_track, lookup_track, client_track, QUALITIES
from .engine_contract import Result, Status, valid_result

@app.get("/api/v1/playback/{platform}/{song_id}")
def platform_playback(platform: str, song_id: str, quality: str = "128k", title: str = "", artist: str = "", album: str = "", album_id: str = "", duration: float = 0, song_number: int = 0, media_mid: str = "", album_mid: str = "", track_hash: str = ""):
    if platform not in ("tx","kw","kg") or quality not in QUALITIES:
        raise HTTPException(422,"无效平台或音质")
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,128}",song_id):
        raise HTTPException(422,"无效歌曲 ID")
    with database() as db:
        known = db.execute("SELECT payload FROM variant WHERE platform=? AND kind='song' AND original=?",(platform,song_id)).fetchone()
    try:
        # Reuse the original track's metadata; never search for another track
        # or require a second platform metadata HTTP request during playback.
        supplied = client_track(platform,song_id,title,artist,album,album_id,duration,
                                song_number,media_mid,album_mid,track_hash)
        item = json.loads(known[0]) if known else supplied
        if known and supplied:
            for key,value in supplied.items():
                if value not in (None,"",0) and not item.get(key):
                    item[key] = value
        result = resolve_configured_track(platform,song_id,quality,item)
    except (OSError, ValueError, TypeError, KeyError, AttributeError):
        raise HTTPException(503,"歌曲信息暂不可用",headers={"Retry-After":"5"})
    if result.status in (Status.ERROR,Status.TIMEOUT):
        raise HTTPException(503,"解析暂不可用",headers={"Retry-After":"5"})
    if result.status != Status.OK or not valid_result(result):
        raise HTTPException(404,"当前没有授权播放地址")
    return Response(cat.dump(dict(url=result.url,track_id=song_id,resolved_source=platform,
        quality=result.quality,expires_in=result.expires_in,provider="studio-lx")),
        media_type="application/json",headers={"Cache-Control":"no-store"})


# Inert source management, independent of the playback API.
from .lx_store import PrivateSourceStore
from .lx_inventory import MAX_BACKUP

def source_store():
    return PrivateSourceStore(Path(os.environ.get("STUDIO_LX_DIR",str(Path(os.environ.get("STUDIO_DB","/var/lib/musicxstudio/studio.db")).parent/"lx-private"))))

@app.get("/admin/engines",dependencies=[Depends(admin)])
def engine_status():
    from .standby_management import status
    return status()

@app.get("/admin/sources",dependencies=[Depends(admin)])
def source_inventory():
    return source_store().list_inventory()

@app.post("/admin/sources/import",dependencies=[Depends(admin)])
async def source_import(req:Request):
    raw=bytearray()
    async for chunk in req.stream():
        raw.extend(chunk)
        if len(raw)>MAX_BACKUP:
            raise HTTPException(413,"备份文件过大")
    try:
        return source_store().import_inventory(bytes(raw),retain_scripts=True)
    except (ValueError,TypeError,UnicodeError):
        raise HTTPException(422,"音源备份格式无效") from None

@app.post("/admin/sources/import-js",dependencies=[Depends(admin)])
async def source_import_js(req:Request):
    raw=bytearray()
    async for chunk in req.stream():
        raw.extend(chunk)
        if len(raw)>1024*1024:
            raise HTTPException(413,"脚本文件过大")
    try:
        text=raw.decode("utf-8-sig")
        match=re.search(r"^\s*\*\s*@name\s+([^\r\n]+)",text,re.M)
        name=match.group(1).strip()[:256] if match else "未命名音源"
        backup=json.dumps({"imported":[{"name":name,"script":text,"platforms":[]}]}).encode()
        return source_store().import_inventory(backup,retain_scripts=True)
    except (ValueError,TypeError,UnicodeError):
        raise HTTPException(422,"脚本格式无效") from None


def web_source_fields(name, values):
    name=name.strip()
    if not name or len(name)>256 or len(values)>4 or any(p not in ("wy","tx","kg","kw") for p in values):
        raise HTTPException(422,"名称或平台无效")
    return name,sorted(set(values))

@app.post("/admin/sources/stage",dependencies=[Depends(admin)])
async def source_stage(req:Request,name:str,platforms:str=""):
    name,proposed=web_source_fields(name,platforms.split(",") if platforms else [])
    raw=bytearray()
    async for chunk in req.stream():
        if len(raw)+len(chunk)>1024*1024:
            raise HTTPException(413,"脚本文件过大")
        raw.extend(chunk)
    try:
        return source_store().stage_web(name,bytes(raw),proposed)
    except FileExistsError:
        raise HTTPException(409,"音源已入库") from None
    except (ValueError,TypeError,UnicodeError,IndexError):
        raise HTTPException(422,"脚本格式无效") from None

class WebSourceEdit(BaseModel):
    name:str
    platforms:list[str]=Field(default_factory=list)

@app.post("/admin/sources/draft/{fingerprint}",dependencies=[Depends(admin)])
def source_edit(fingerprint:str,data:WebSourceEdit):
    if not re.fullmatch(r"[0-9a-f]{64}",fingerprint):
        raise HTTPException(422,"音源编号无效")
    name,proposed=web_source_fields(data.name,data.platforms)
    try:
        return source_store().edit_web(fingerprint,name,proposed)
    except KeyError:
        raise HTTPException(404,"音源不存在") from None
    except PermissionError:
        raise HTTPException(409,"仅可编辑未审核网页草稿") from None

@app.post("/admin/sources/draft/{fingerprint}/delete",dependencies=[Depends(admin)])
def source_delete(fingerprint:str):
    if not re.fullmatch(r"[0-9a-f]{64}",fingerprint):
        raise HTTPException(422,"音源编号无效")
    try:
        return source_store().edit_web(fingerprint,"",[],delete=True)
    except KeyError:
        raise HTTPException(404,"音源不存在") from None
    except PermissionError:
        raise HTTPException(409,"仅可删除未审核网页草稿") from None
