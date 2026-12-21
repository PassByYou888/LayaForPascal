#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""Diagnostic: does the service keep a live caller on its uid list?

Run the service, then run this against it. It calls ``laya.echo`` once a second
for ``--seconds`` and prints the uid the service saw in ``meta.uid``. While it
runs, the service log should show ``poll alive=1 dead=0``; if it shows
``alive=0`` the caller was declared dead while still calling, which is the bug
this script exists to catch.

Keep this file: it is the regression test for the liveness policy.
"""

from __future__ import annotations

import argparse
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "py")))

from layaservice import config  # noqa: E402

config.ensure_lingofuse_importable()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--endpoint", default="ipc:laya_service")
    ap.add_argument("--app", default="laya_service")
    ap.add_argument("--seconds", type=float, default=18.0)
    ap.add_argument("--interval", type=float, default=2.0)
    args = ap.parse_args()

    from lingofuse import C4

    client = C4(args.app, args.endpoint, timeout=15000)
    print("[probe] connected to %s" % args.endpoint, flush=True)
    started = time.time()
    n = 0
    while time.time() - started < args.seconds:
        n += 1
        t0 = time.time()
        try:
            resp = client.call("laya.echo", {"n": n})
        except Exception as exc:  # noqa: BLE001
            print("[probe] call %d failed: %s: %s" % (n, type(exc).__name__, exc), flush=True)
            return 1
        ms = (time.time() - t0) * 1000.0
        if not isinstance(resp, dict) or not resp.get("ok"):
            print("[probe] call %d bad envelope: %r" % (n, resp), flush=True)
            return 1
        meta = resp.get("meta") or {}
        print("[probe] call %-2d uid=%s elapsed=%.1fms" % (n, (meta.get("uid") or "-")[:8], ms), flush=True)
        time.sleep(args.interval)
    print("[probe] done, %d calls in %.1fs" % (n, time.time() - started), flush=True)
    try:
        # Announce the exit so the service can free the model immediately
        # instead of waiting for CALLER_TTL_S.
        bye = client.call("laya.bye", {"reason": "probe finished"})
        print("[probe] bye -> %r" % (bye.get("data") if isinstance(bye, dict) else bye), flush=True)
    except Exception as exc:  # noqa: BLE001
        print("[probe] bye failed: %s" % exc, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
