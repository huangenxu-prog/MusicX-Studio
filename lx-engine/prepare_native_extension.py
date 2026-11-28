"""Prepare a locally signed, URL-only fork of the pinned upstream LX extension.

The upstream runtime, isolate preload, source manager, metadata mapper and
HTTP request implementation remain unchanged. No source scripts are included.
"""
from pathlib import Path
import subprocess
import sys

UPSTREAM = "1d88ccad40e823e52e9255953a87939b9e0d4af3"

def replace_once(path, old, new):
    data = path.read_text(encoding="utf-8")
    if data.count(old) != 1:
        raise RuntimeError(f"Unexpected upstream source: {path}")
    path.write_text(data.replace(old, new, 1), encoding="utf-8")

def prepare(root):
    actual = subprocess.check_output(
        ["git", "-C", str(root), "rev-parse", "HEAD"], text=True
    ).strip()
    if actual != UPSTREAM:
        raise RuntimeError("Upstream revision mismatch")
    config = root / "config.ts"
    isolate = root / "src/main/isolate/index.ts"
    online = root / "src/main/onlineResource/index.ts"
    # A locally signed derivative must not impersonate the upstream release.
    replace_once(config, "id: 'lx-api-source-loader',", "id: 'musicxstudio-lx-direct',")
    replace_once(config, "name: 'LX Music API Source Loader',", "name: 'LX Music API Source Loader (Studio Direct)',")
    replace_once(config, "  download_url_template: 'https://github.com/any-listen/any-listen-extension-lx-api-source-loader/releases/download/v{version}',\n", "")
    # Preserve the administrator's existing four-source configuration.
    replace_once(config, "        max: 3,\n", "")
    # The player, not the server, opens the media URL. Do not issue Range GET.
    replace_once(isolate, "import { verifyUrl } from '../shared/utils'\n", "")
    replace_once(isolate, "): Promise<string> => {\n  const [targetScript, targetType]", "): Promise<{ url: string; quality: string }> => {\n  const [targetScript, targetType]")
    replace_once(isolate, """    .then(async (url) => {
      url = await verifyUrl(url)
      return url
    })""", "    .then((url) => ({ url, quality: targetType }))")
    # Errors may include signed URLs. Leave upstream retry behavior intact.
    replace_once(isolate, "${(error as Error).message}", "${(error as Error).name}")
    replace_once(online, "import { configuration, console, musicUtils, registerResourceAction } from '../shared/hostAPI'", "import { registerResourceAction } from '../shared/hostAPI'")
    replace_once(online, """      let url = await getMusicUrl(params.musicInfo, quality)
      console.log(`${params.musicInfo.name}, ${params.musicInfo.meta.source}, ${quality}: ${url}`)
      url = await musicUtils.createProxyUrl(url, {}, (await configuration.getConfigs<[boolean]>(['enabledCache']))[0])
      console.log(`proxy: ${url}`)
      return { quality, url }""", "      return getMusicUrl(params.musicInfo, quality)")
    changed = subprocess.check_output(["git","-C",str(root),"diff","--name-only"],text=True).splitlines()
    assert set(changed) == {"config.ts","src/main/isolate/index.ts","src/main/onlineResource/index.ts"}, changed
    assert (root / "LICENSE").is_file()
    print("NATIVE_LX_PATCH_OK", actual)

if __name__ == "__main__":
    prepare(Path(sys.argv[1]).resolve())
