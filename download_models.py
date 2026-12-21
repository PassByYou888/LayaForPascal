#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Download the Laya model checkpoints from ModelScope.

The three checkpoints live in the public ModelScope repositories
``PassByYou888/laya``, ``PassByYou888/laya-multilingual`` and
``PassByYou888/laya-typed-decisions``.  This script is the single entry point
for both source systems in this repository:

* ``--target python`` uses ``python/scripts/fetch_models.py`` and writes the
  flat layout ``python/models/laya``, ``laya-multilingual`` and
  ``laya-typed-decisions``.
* ``--target cpp`` uses ``cpp/scripts/download_model.py`` and writes the C++
  layout ``cpp/models/laya`` with ``multilingual`` / ``typed-decisions``
  subdirectories.
* ``--target all`` (default) does both.

Examples::

    python download_models.py
    python download_models.py --target python --check
    python download_models.py --target cpp --check
    python download_models.py --target python --only laya-multilingual
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def _run(argv) -> int:
    print("[download_models] " + " ".join(argv), flush=True)
    return subprocess.call(argv)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--target", choices=("python", "cpp", "all"), default="all",
                    help="which source system to fetch models for (default: all)")
    ap.add_argument("--check", action="store_true", help="verify local files without downloading")
    ap.add_argument("--force", action="store_true", help="Python: re-download even if files exist")
    ap.add_argument("--variant", choices=("english", "multilingual", "typed-decisions", "all"), default="all",
                    help="C++ checkpoint variant (default: all)")
    ap.add_argument("--only", action="append",
                    choices=("laya", "laya-multilingual", "laya-typed-decisions"),
                    help="Python checkpoint to fetch (repeatable)")
    ap.add_argument("--dest", default=None,
                    help="override model root (only with a single --target)")
    args = ap.parse_args(argv)

    if args.dest and args.target == "all":
        ap.error("--dest requires --target python or --target cpp")

    ok = True
    if args.target in ("python", "all"):
        cmd = [sys.executable, os.path.join(HERE, "python", "scripts", "fetch_models.py")]
        if args.check:
            cmd.append("--check")
        if args.force:
            cmd.append("--force")
        if args.dest:
            cmd.extend(["--dest", args.dest])
        for name in args.only or []:
            cmd.extend(["--only", name])
        ok = (_run(cmd) == 0) and ok

    if args.target in ("cpp", "all"):
        cmd = [sys.executable, os.path.join(HERE, "cpp", "scripts", "download_model.py"),
               "--source", "modelscope", "--variant", args.variant]
        if args.check:
            cmd.append("--check")
        if args.dest:
            cmd.extend(["--dest", args.dest])
        ok = (_run(cmd) == 0) and ok

    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())