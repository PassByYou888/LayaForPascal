#!/usr/bin/env python3
"""Download a pinned checkpoint into the local model store.

Two sources:

* ``modelscope`` (default) - the author's ModelScope mirror
  ``PassByYou888/laya*`` (byte-identical to upstream ``convaiinnovations/*``,
  SHA256 in the Python system's INSTALL.md), stdlib only - no huggingface_hub
  needed.
  https://www.modelscope.cn/models/PassByYou888/laya
  https://www.modelscope.cn/models/PassByYou888/laya-multilingual
  https://www.modelscope.cn/models/PassByYou888/laya-typed-decisions
* ``hf`` - HuggingFace hub via hf-mirror, at the pinned revision below.
"""
import os

# 必须在 import huggingface_hub 之前设置，否则内部常量已初始化，镜像不生效
os.environ.setdefault("HF_ENDPOINT", "https://hf-mirror.com")

import argparse
import json
import shutil
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
p.add_argument('--revision', default='1c5edc17a7acd8701df6fc341c0d179f1c62c982')
p.add_argument('--variant', choices=['english', 'multilingual', 'typed-decisions', 'all'], default='english')
p.add_argument('--source', choices=['modelscope', 'hf'], default='modelscope',
               help='modelscope = PassByYou888/laya* mirror (default, stdlib only); hf = HuggingFace via hf-mirror')
p.add_argument('--dest', default=None,
               help='model store root (default: <repo>/models/laya; with --layout flat: <repo>/models)')
p.add_argument('--layout', choices=['nested', 'flat'], default='nested',
               help='nested = models/laya/{english,multilingual,typed-decisions} (default); '
                    'flat = models/laya, laya-multilingual, laya-typed-decisions (shared with Python)')
p.add_argument('--check', action='store_true', help='verify local model files without downloading')
a = p.parse_args()
variants = ['english', 'multilingual', 'typed-decisions'] if a.variant == 'all' else [a.variant]
if a.dest:
    root = Path(a.dest).resolve()
elif a.layout == 'flat':
    root = Path(__file__).resolve().parents[2] / 'models'
else:
    root = Path(__file__).resolve().parents[1] / 'models' / 'laya'

# ----------------------------------------------------------------------
# ModelScope mirror (stdlib only)
# ----------------------------------------------------------------------
MS_ENDPOINT = "https://www.modelscope.cn/api/v1/models/{repo}/repo?Revision=master&FilePath={path}"
MS_FILES = ('model.safetensors', 'rl_agent_config.json', 'config.json', 'configuration.json',
            'encoder/config.json', 'tokenizer/tokenizer.json', 'tokenizer/tokenizer_config.json')
MS_REPOS = {
    'english': 'PassByYou888/laya',
    'multilingual': 'PassByYou888/laya-multilingual',
    'typed-decisions': 'PassByYou888/laya-typed-decisions',
}
MS_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) laya.cpp-download/1.0"
MS_CHUNK = 1 << 20


def _ms_sizes(repo):
    url = "https://www.modelscope.cn/api/v1/models/%s/repo/files?Revision=master&Recursive=true" % repo
    req = urllib.request.Request(url, headers={"User-Agent": MS_UA})
    with urllib.request.urlopen(req, timeout=60) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    out = {}
    for item in (data.get("Data") or {}).get("Files") or []:
        if item.get("Type") == "tree":
            continue
        out[item.get("Path")] = int(item.get("Size") or 0)
    return out


def _ms_fetch(repo, rel, dest, size):
    """One file with Range resume -> True when complete."""
    if dest.is_file() and (not size or dest.stat().st_size == size):
        print("    [skip] %s" % rel)
        return True
    dest.parent.mkdir(parents=True, exist_ok=True)
    part = dest.with_name(dest.name + '.part')
    have = part.stat().st_size if part.is_file() else 0
    if size and have > size:
        part.unlink()
        have = 0
    url = MS_ENDPOINT.format(repo=repo, path=urllib.parse.quote(rel))
    for attempt in range(1, 4):
        have = part.stat().st_size if part.is_file() else 0
        req = urllib.request.Request(url)
        req.add_header("User-Agent", MS_UA)
        req.add_header("Range", "bytes=%d-" % have)
        try:
            with urllib.request.urlopen(req, timeout=60) as resp, open(part, "ab" if have else "wb") as out:
                while True:
                    chunk = resp.read(MS_CHUNK)
                    if not chunk:
                        break
                    out.write(chunk)
        except urllib.error.HTTPError as exc:
            print("    [error] HTTP %s for %s (attempt %d)" % (exc.code, rel, attempt))
            if exc.code in (403, 404):
                return False
        except Exception as exc:  # noqa: BLE001
            print("    [error] %s: %s (attempt %d)" % (type(exc).__name__, exc, attempt))
        if size and part.is_file() and part.stat().st_size == size:
            shutil.move(str(part), str(dest))
            print("    [ok] %s" % rel)
            return True
        if attempt < 3:
            time.sleep(1.0 * attempt)
    print("    [error] giving up on %s (partial kept as .part)" % rel)
    return False


def _variant_dir(variant, layout=None):
    target_layout = layout or a.layout
    if target_layout == 'flat':
        return root / ('laya' + ('' if variant == 'english' else '-' + variant))
    return root if variant == 'english' else root / variant


def _missing_files(variant, layout=None):
    sub = _variant_dir(variant, layout)
    return [rel for rel in MS_FILES if not (sub / rel).is_file() or (sub / rel).stat().st_size <= 0]


def download_modelscope(variant, layout=None):
    repo = MS_REPOS[variant]
    sub = _variant_dir(variant, layout)
    missing = _missing_files(variant, layout)
    if not missing:
        rev_file = sub / 'REVISION'
        if not rev_file.exists():
            rev_file.write_text('modelscope:master\n')
        print("[skip] %s already present at %s" % (variant, sub))
        return True
    print("[modelscope] %s  <-  %s" % (variant, repo))
    sizes = _ms_sizes(repo)
    ok = True
    for rel in MS_FILES:
        if rel not in sizes:
            print("    [warn] %s missing in repo listing, skipped" % rel)
            continue
        ok = _ms_fetch(repo, rel, sub / rel.replace('/', os.sep), sizes[rel]) and ok
    rev_file = sub / 'REVISION'
    if not rev_file.exists():
        rev_file.write_text('modelscope:master\n')
    print(sub)
    return ok


# ----------------------------------------------------------------------
# main
# ----------------------------------------------------------------------
if a.check:
    ok = True
    for variant in variants:
        missing = _missing_files(variant)
        sub = _variant_dir(variant)
        if missing:
            print("[missing] %-16s %s" % (variant, ", ".join(missing)))
            ok = False
        else:
            print("[ready]   %-16s %s" % (variant, sub))
    sys.exit(0 if ok else 1)

if a.source == 'modelscope':
    ok = True
    for variant in variants:
        ok = download_modelscope(variant) and ok
    sys.exit(0 if ok else 1)

from huggingface_hub import snapshot_download

for variant in variants:
    prefix = '' if variant == 'english' else variant + '/'
    snapshot_download('convaiinnovations/laya', revision=a.revision, local_dir=root,
                      endpoint="https://hf-mirror.com",   # 显式传参，双保险
                      allow_patterns=[prefix + x for x in ['model.safetensors', 'rl_agent_config.json', 'encoder/*', 'tokenizer/*']])
    (root / prefix / 'REVISION').write_text(a.revision + '\n')
    print(root / prefix)