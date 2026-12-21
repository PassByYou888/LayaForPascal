#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""One-line launcher for the laya decision service.

    py laya.py                    start the service on ipc:laya_service
    py laya.py --health           print one health JSON and exit
    py laya.py --selftest         run one prediction in process and exit
    py laya.py --idle-exit      opt in: exit 5 s after the last caller leaves
    py laya.py --no-idle-exit   stay resident forever (default)
    py laya.py --verbose          log every call and every liveness poll

Every path is derived from this file, so the whole X:\\laya tree can be copied
to another machine or another drive and still start with a single command:

    X:\\laya\\laya.py          <- this launcher
    X:\\laya\\laya\\           <- laya checkout (the importable package is
                                  X:\\laya\\laya\\laya)
    X:\\laya\\py\\layaservice  <- the LingoFuse bridge exposed to Pascal
    X:\\laya\\models\\         <- the checkpoints

Nothing here depends on an installed ``laya`` package. That is deliberate: the
copy in this directory is the one that runs, so editing it takes effect on the
next start without reinstalling anything.
"""

from __future__ import annotations

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CHECKOUT = os.path.join(HERE, "laya")   # repository copy; holds the laya package
BRIDGE = os.path.join(HERE, "py")       # layaservice, the LF bridge

# The checkout goes first so a stray site-packages copy can never shadow it.
for path in (BRIDGE, CHECKOUT):
    if os.path.isdir(path):
        while path in sys.path:
            sys.path.remove(path)
        sys.path.insert(0, path)


def _explain_missing_dependency(exc: Exception) -> int:
    """Turn the usual "no torch" failure into something actionable."""
    sys.stderr.write(
        "\n[laya.py] cannot start the service: %s: %s\n\n"
        "This launcher needs Python 3.10+ with torch + transformers + safetensors +\n"
        "huggingface_hub + numpy + vegaml + cryptography and the bundled LingoFuse\n"
        "package. Install the Python dependencies, for example:\n\n"
        "    \"%s\" -m pip install torch --index-url https://download.pytorch.org/whl/cpu\n"
        "    \"%s\" -m pip install \"transformers>=4.48\" safetensors huggingface_hub numpy vegaml cryptography\n\n"
        "Run \"%s\" --health from the launcher directory to see the exact missing module.\n"
        % (type(exc).__name__, exc, sys.executable, sys.executable,
           os.path.join(HERE, "laya.py"))
    )
    return 2


def main(argv) -> int:
    if not os.path.isdir(os.path.join(CHECKOUT, "laya")):
        sys.stderr.write(
            "[laya.py] the laya checkout is missing: %s\n"
            "Expected a copy of the laya repository there (the directory that\n"
            "contains the laya/ package, pyproject.toml and README.md).\n"
            % CHECKOUT
        )
        return 2

    try:
        from layaservice.main import main as service_main
    except Exception as exc:  # noqa: BLE001 - any import error is a start-up error
        return _explain_missing_dependency(exc)

    return service_main(argv)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
