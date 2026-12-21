#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Download Laya C++ checkpoints from ModelScope (PassByYou888/laya*).

Thin wrapper around scripts/download_model.py.  Defaults to --source modelscope
and --variant all; explicit flags (--variant english, --check, --dest DIR,
--source hf) are forwarded unchanged.
"""
from __future__ import annotations

import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "scripts", "download_model.py")


def main(argv=None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    if not os.path.isfile(SCRIPT):
        sys.stderr.write("[download_models] missing %s\n" % SCRIPT)
        return 2
    if "--source" not in args:
        args = ["--source", "modelscope"] + args
    if "--variant" not in args:
        args = ["--variant", "all"] + args
    return subprocess.call([sys.executable, SCRIPT] + args)


if __name__ == "__main__":
    sys.exit(main())