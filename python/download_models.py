#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Download Laya Python checkpoints from ModelScope (PassByYou888/laya*).

Thin wrapper around scripts/fetch_models.py.  All arguments are forwarded,
e.g. --only laya-multilingual, --check, --force, --dest DIR.
"""
from __future__ import annotations

import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "scripts", "fetch_models.py")


def main(argv=None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    if not os.path.isfile(SCRIPT):
        sys.stderr.write("[download_models] missing %s\n" % SCRIPT)
        return 2
    return subprocess.call([sys.executable, SCRIPT] + argv)


if __name__ == "__main__":
    sys.exit(main())