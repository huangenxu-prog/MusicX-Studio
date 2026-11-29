"""Install the approved catalog, replacing complete asset sets with verified HD originals."""
import hashlib
import json
from pathlib import Path
import shutil
import zipfile
import xml.etree.ElementTree as ET

root = Path("MusicX/Assets.xcassets")
base = Path("MusicX-Studio-EditorialAssets.zip")
patches = [
    ("MusicX-Studio-HD-Assets-Part1.zip", "2e4da70375447a7393ad6be72515091db89d3b40", {"studio_chart_hot.imageset", "studio_chart_new.imageset", "studio_chart_rising.imageset", "studio_scene_morning.imageset", "studio_scene_fitness.imageset", "studio_category_pop.imageset", "studio_category_light.imageset", "studio_category_western.imageset", "studio_featured_daily.imageset", "studio_category_classic.imageset"}),
    ("MusicX-Studio-HD-Assets-Part2.zip", "25d8f034b253c61a40abc28dfa06c6525d63bb56", {"studio_featured_favorites.imageset", "studio_featured_shuffle.imageset", "studio_featured_radio.imageset", "studio_featured_discover.imageset"}),
]
with zipfile.ZipFile(base) as z:
    assert z.testzip() is None
    z.extractall(root)
installed = set()
for filename, expected_hash, expected in patches:
    patch = Path(filename)
    blob = patch.read_bytes()
    assert hashlib.sha1(b"blob " + str(len(blob)).encode() + b"\0" + blob).hexdigest() == expected_hash, filename
    assert not installed.intersection(expected)
    with zipfile.ZipFile(patch) as z:
        assert z.testzip() is None
        members = [n for n in z.namelist() if not n.endswith("/")]
        assert len(members) == len(set(members)) == 2 * len(expected)
        assert all(len(Path(n).parts) == 2 and Path(n).parts[0] in expected and ".." not in Path(n).parts for n in members)
        assert {Path(n).parts[0] for n in members} == expected
        for name in expected:
            manifest = json.loads(z.read(name + "/Contents.json"))
            files = [row["filename"] for row in manifest["images"] if "filename" in row]
            assert len(files) == 1
            assert set(n for n in members if n.startswith(name + "/")) == {name + "/Contents.json", name + "/" + files[0]}
            if files[0].endswith(".svg"):
                assert manifest["properties"]["preserves-vector-representation"] is True
                svg = ET.fromstring(z.read(name + "/" + files[0]))
                assert svg.tag.endswith("}svg")
                assert all(not node.tag.endswith("}text") for node in svg.iter())
        for name in expected:
            shutil.rmtree(root / name, ignore_errors=True)
        z.extractall(root)
    installed.update(expected)
for name in installed:
    folder = root / name
    manifest = json.loads((folder / "Contents.json").read_text())
    assert {p.name for p in folder.iterdir()} == {"Contents.json"} | {row["filename"] for row in manifest["images"] if "filename" in row}
assert len([p for p in root.iterdir() if p.is_dir()]) == 28
assert len(installed) == 14
print("Installed 14 verified HD replacements; 13 original covers and app icon retained.")
