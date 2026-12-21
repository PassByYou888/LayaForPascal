#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Download the Laya model checkpoints from ModelScope.

The three checkpoints live in the public ModelScope repositories
``PassByYou888/laya``, ``PassByYou888/laya-multilingual`` and
``PassByYou888/laya-typed-decisions``.  This script is the single entry point
for both source systems in this repository and writes one shared model store
at ``<repo>/models``:

* ``<repo>/models/laya``, ``laya-multilingual`` and ``laya-typed-decisions``
  are used by the Python runtime (``python/laya.py``) via its shared ``models/`` fallback.
* ``<repo>/models/laya-multilingual`` and ``laya-typed-decisions`` are resolved
  by the C++ service via the flat layout (``--layout flat --dest <repo>/models``).
  Both backends read the same downloaded weights.

Examples::

    python download_models.py
    python download_models.py --check
    python download_models.py --target python --check
    python download_models.py --target cpp --check
    python download_models.py --only laya-multilingual
    python download_models.py --dest D:/laya_models
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_MODELS = os.path.join(HERE, "models")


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
    ap.add_argument("--dest", default=DEFAULT_MODELS,
                    help="shared model root (default: <repo>/models)")
    args = ap.parse_args(argv)
    dest = os.path.abspath(args.dest)

    ok = True
    if args.target in ("python", "all"):
        cmd = [sys.executable, os.path.join(HERE, "python", "scripts", "fetch_models.py"),
               "--dest", dest]
        if args.check:
            cmd.append("--check")
        if args.force:
            cmd.append("--force")
        for name in args.only or []:
            cmd.extend(["--only", name])
        ok = (_run(cmd) == 0) and ok

    if args.target in ("cpp", "all"):
        cmd = [sys.executable, os.path.join(HERE, "cpp", "scripts", "download_model.py"),
               "--source", "modelscope", "--variant", args.variant,
               "--layout", "flat", "--dest", dest]
        if args.check:
            cmd.append("--check")
        ok = (_run(cmd) == 0) and ok

    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
