#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""Download the three laya encoder checkpoints from ModelScope into a local mirror.

Why a local mirror: HuggingFace is not reachable from many LAN hosts, while
ModelScope is. laya itself only needs a directory that holds
``rl_agent_config.json`` + ``model.safetensors`` + ``tokenizer/`` + ``encoder/``,
so once the files are on disk ``Router`` can be pointed at the directory and the
service runs completely offline.

Two sources are available (``--source``):

* ``mirror`` (default) - the checkpoints uploaded to the author's own
  ModelScope account as byte-identical mirrors:
  https://www.modelscope.cn/models/PassByYou888/laya
  https://www.modelscope.cn/models/PassByYou888/laya-multilingual
  https://www.modelscope.cn/models/PassByYou888/laya-typed-decisions
* ``upstream`` - the original convaiinnovations/* repositories on ModelScope.

Layout produced under ``<laya>/models``::

    models/
      laya/                    # checkpoint name "english" / alias "laya"
        model.safetensors
        rl_agent_config.json
        config.json
        encoder/config.json
        tokenizer/tokenizer.json
        tokenizer/tokenizer_config.json
      laya-multilingual/       # checkpoint name "multilingual"
      laya-typed-decisions/    # checkpoint name "typed-decisions"
      MANIFEST.json

Only the files the engine reads are fetched: weights, configs and the
tokenizer. Images, READMEs and eval plots from the repo are skipped.

Usage (no absolute path is required anywhere)::

    python fetch_models.py                 # fetch into ../models (from the mirror)
    python fetch_models.py --only laya     # fetch a single checkpoint
    python fetch_models.py --check         # verify what is already on disk
    python fetch_models.py --source upstream   # fetch from convaiinnovations/* instead
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

# ----------------------------------------------------------------------
# Registry: checkpoint directory -> ModelScope repo + the files we need.
# ----------------------------------------------------------------------
ENDPOINT = "https://www.modelscope.cn/api/v1/models/{repo}/repo?Revision={rev}&FilePath={path}"

CHECKPOINT_NAMES = ("laya", "laya-multilingual", "laya-typed-decisions")

# ----------------------------------------------------------------------
# Sources: checkpoint directory -> ModelScope repo + revision.
#   mirror   = 作者自己账号下的 ModelScope 镜像（与上游权重逐字节一致）
#   upstream = 原始 convaiinnovations/* 仓库
# ----------------------------------------------------------------------
SOURCES = {
    "mirror": {
        "laya": ("PassByYou888/laya", "master"),
        "laya-multilingual": ("PassByYou888/laya-multilingual", "master"),
        "laya-typed-decisions": ("PassByYou888/laya-typed-decisions", "master"),
    },
    "upstream": {
        "laya": ("convaiinnovations/laya", "master"),
        "laya-multilingual": ("convaiinnovations/laya-multilingual", "master"),
        "laya-typed-decisions": ("convaiinnovations/laya-typed-decisions", "master"),
    },
}
DEFAULT_SOURCE = "mirror"

# 默认来源的注册表（保留旧名字，外部脚本 import CHECKPOINTS 仍然可用）
CHECKPOINTS = SOURCES[DEFAULT_SOURCE]

# Files the laya loader touches, relative to the repo root.
WANTED = (
    "model.safetensors",
    "rl_agent_config.json",
    "config.json",
    "configuration.json",
    "encoder/config.json",
    "tokenizer/tokenizer.json",
    "tokenizer/tokenizer_config.json",
)

CHUNK = 1 << 20  # 1 MiB

# The ModelScope CDN drops a connection that arrives with a non-browser agent,
# and answers a plain GET on a weight file with a redirect it will not complete.
# A browser agent plus an explicit byte range is the combination that works.
USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) layaservice-fetch/1.0"


def log(msg: str) -> None:
    """Single-line status output; every line is ASCII so it survives any console."""
    sys.stdout.write(msg + "\n")
    sys.stdout.flush()


def human(n: float) -> str:
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return "%.1f%s" % (n, unit)
        n /= 1024.0
    return "%.1fGB" % n


def fetch_one(repo: str, rev: str, rel_path: str, dest_file: str, expect_size: int) -> bool:
    """Download one file with resume support. Returns True when the file is complete."""
    if os.path.isfile(dest_file) and os.path.getsize(dest_file) == expect_size:
        log("    [skip] %s (%s)" % (rel_path, human(expect_size)))
        return True

    os.makedirs(os.path.dirname(dest_file), exist_ok=True)
    part = dest_file + ".part"
    have = os.path.getsize(part) if os.path.isfile(part) else 0
    if have > expect_size:  # stale/broken partial file
        os.remove(part)
        have = 0

    url = ENDPOINT.format(repo=repo, rev=rev, path=urllib.parse.quote(rel_path))
    if have:
        log("    [resume] %s from %s" % (rel_path, human(have)))
    else:
        log("    [get] %s (%s)" % (rel_path, human(expect_size)))

    # ModelScope occasionally drops a connection mid-file. Each attempt re-opens
    # the socket with a Range header, so a retry continues where the last one
    # stopped instead of restarting a 800 MB download.
    for attempt in range(1, 4):
        have = os.path.getsize(part) if os.path.isfile(part) else 0
        if have > expect_size:
            os.remove(part)
            have = 0
        req = urllib.request.Request(url)
        req.add_header("User-Agent", USER_AGENT)
        # Always ask for a range: "bytes=0-" gives the whole file with a 206,
        # which is the response the CDN actually serves.
        req.add_header("Range", "bytes=%d-" % have)

        started = time.time()
        written = have
        try:
            with urllib.request.urlopen(req, timeout=60) as resp, open(part, "ab" if have else "wb") as out:
                while True:
                    chunk = resp.read(CHUNK)
                    if not chunk:
                        break
                    out.write(chunk)
                    written += len(chunk)
                    if expect_size:
                        pct = 100.0 * written / expect_size
                        # One carriage-returned line per 5% keeps the log readable.
                        if int(pct) % 5 == 0:
                            sys.stdout.write("\r        %5.1f%%  %s / %s   " % (pct, human(written), human(expect_size)))
                            sys.stdout.flush()
        except urllib.error.HTTPError as exc:
            log("\n    [error] HTTP %s for %s (attempt %d)" % (exc.code, rel_path, attempt))
            if exc.code in (403, 404):
                return False  # nothing to retry
        except Exception as exc:  # noqa: BLE001 - network layer, message is enough
            log("\n    [error] %s: %s (attempt %d)" % (type(exc).__name__, exc, attempt))
        finally:
            if written:
                sys.stdout.write("\r")
                sys.stdout.flush()

        size = os.path.getsize(part) if os.path.isfile(part) else 0
        if expect_size and size == expect_size:
            shutil.move(part, dest_file)
            speed = (size - have) / max(time.time() - started, 1e-6)
            log("    [ok] %s  %s  (%.1f MB/s)" % (rel_path, human(size), speed / (1 << 20)))
            return True
        if attempt < 3:
            log("    [retry] %s at %s / %s" % (rel_path, human(size), human(expect_size)))
            time.sleep(1.0 * attempt)

    log("    [error] giving up on %s (partial kept as .part)" % rel_path)
    return False


def remote_sizes(repo: str, rev: str) -> dict:
    """Ask ModelScope for the file list so progress and resume can be precise."""
    listing = "https://www.modelscope.cn/api/v1/models/%s/repo/files?Revision=%s&Recursive=true" % (repo, rev)
    try:
        with urllib.request.urlopen(listing, timeout=60) as resp:
            data = json.loads(resp.read().decode("utf-8"))
    except Exception as exc:  # noqa: BLE001
        log("  [warn] cannot list %s (%s); sizes will be unknown" % (repo, exc))
        return {}
    out = {}
    for item in (data.get("Data") or {}).get("Files") or []:
        if item.get("Type") == "tree":
            continue
        out[item.get("Path")] = int(item.get("Size") or 0)
    return out


def fetch_checkpoint(name: str, dest_root: str, force: bool = False, source: str = DEFAULT_SOURCE) -> bool:
    registry = SOURCES[source]
    repo, rev = registry[name]
    log("[checkpoint] %s  <-  %s" % (name, repo))
    sizes = remote_sizes(repo, rev)
    target_dir = os.path.join(dest_root, name)
    if force and os.path.isdir(target_dir):
        shutil.rmtree(target_dir, ignore_errors=True)
    ok = True
    for rel in WANTED:
        if rel not in sizes and rel not in ("config.json", "configuration.json"):
            log("    [warn] %s missing in repo listing, skipped" % rel)
            continue
        dest = os.path.join(target_dir, rel.replace("/", os.sep))
        ok = fetch_one(repo, rev, rel, dest, sizes.get(rel, 0)) and ok
    return ok


def verify(dest_root: str) -> bool:
    """Check every checkpoint has the files the loader requires."""
    all_ok = True
    for name in CHECKPOINT_NAMES:
        base = os.path.join(dest_root, name)
        need = WANTED
        missing = [f for f in need if not os.path.isfile(os.path.join(base, f.replace("/", os.sep)))]
        if missing:
            log("[missing] %-22s %s" % (name, ", ".join(missing)))
            all_ok = False
        else:
            total = 0
            for root, _dirs, files in os.walk(base):
                for f in files:
                    total += os.path.getsize(os.path.join(root, f))
            log("[ready]   %-22s %s" % (name, human(total)))
    return all_ok


def main() -> int:
    here = os.path.dirname(os.path.abspath(__file__))
    default_dest = os.path.normpath(os.path.join(here, "..", "models"))

    ap = argparse.ArgumentParser(description="Fetch laya encoder checkpoints from ModelScope")
    ap.add_argument("--dest", default=default_dest, help="model root (default: <laya>/models)")
    ap.add_argument("--only", action="append", choices=sorted(CHECKPOINT_NAMES), help="fetch one checkpoint (repeatable)")
    ap.add_argument("--source", choices=sorted(SOURCES), default=DEFAULT_SOURCE,
                    help="ModelScope source: mirror = PassByYou888/* (default), upstream = convaiinnovations/*")
    ap.add_argument("--force", action="store_true", help="re-download even when the file already matches")
    ap.add_argument("--check", action="store_true", help="only verify the local mirror")
    args = ap.parse_args()

    dest_root = os.path.abspath(args.dest)
    os.makedirs(dest_root, exist_ok=True)
    log("[root] %s" % dest_root)

    if args.check:
        return 0 if verify(dest_root) else 1

    names = args.only or list(CHECKPOINT_NAMES)
    ok = True
    for name in names:
        ok = fetch_checkpoint(name, dest_root, args.force, args.source) and ok

    registry = SOURCES[args.source]
    manifest = {
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%S"),
        "source": "modelscope",
        "source_name": args.source,
        "checkpoints": {name: {"repo": registry[name][0], "revision": registry[name][1]} for name in CHECKPOINT_NAMES},
    }
    with open(os.path.join(dest_root, "MANIFEST.json"), "w", encoding="utf-8") as fh:
        json.dump(manifest, fh, indent=2, ensure_ascii=False)

    log("")
    ok = verify(dest_root) and ok
    log("[done] %s" % ("all checkpoints ready" if ok else "some files are incomplete"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
