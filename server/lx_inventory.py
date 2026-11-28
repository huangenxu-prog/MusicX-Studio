"""Offline backup inventory. Does not execute, persist or enable scripts."""
import hashlib
import json
from dataclasses import dataclass

MAX_BACKUP = 8 * 1024 * 1024
MAX_SCRIPT = 1024 * 1024
PLATFORMS = frozenset(("wy","tx","kg","kw","mg"))
BUILTINS = frozenset(("builtin-hello-world","builtin-xinghai","builtin-hyw","builtin-fish"))

@dataclass(frozen=True)
class Inventory:
    imported: tuple
    builtin_preferences: tuple
    duplicates: int

def platforms(value):
    if not isinstance(value,list) or any(not isinstance(p,str) for p in value):
        raise ValueError("invalid platform configuration")
    return sorted(set(value) & PLATFORMS)

def inspect_backup(raw):
    if not isinstance(raw,bytes) or len(raw)>MAX_BACKUP:
        raise ValueError("invalid backup size")
    data=json.loads(raw)
    if not isinstance(data,dict):
        raise ValueError("invalid backup object")
    rows=data.get("imported")
    prefs=data.get("bundledPlatforms",{})
    if not isinstance(rows,list) or len(rows)>100 or not isinstance(prefs,dict):
        raise ValueError("invalid backup entries")
    seen=set()
    imported=[]
    duplicates=0
    for row in rows:
        if not isinstance(row,dict):
            raise ValueError("invalid source entry")
        script=row.get("script")
        name=row.get("name")
        if not isinstance(script,str) or not script.strip() or len(script.encode("utf-8"))>MAX_SCRIPT:
            raise ValueError("invalid script")
        if not isinstance(name,str) or not name.strip() or len(name)>256:
            raise ValueError("invalid source name")
        digest=hashlib.sha256(script.encode("utf-8")).hexdigest()
        requested=platforms(row.get("platforms",[]))
        if digest in seen:
            duplicates+=1
            continue
        seen.add(digest)
        imported.append({"fingerprint":digest,"name":name,"requested_platforms":requested,
                         "enabled":False,"review_required":True})
    builtin=[]
    for key,value in prefs.items():
        if key not in BUILTINS:
            raise ValueError("unknown bundled source")
        builtin.append({"id":key,"requested_platforms":platforms(value),
                        "script_required":True,"enabled":False})
    return Inventory(tuple(imported),tuple(builtin),duplicates)
