#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""End-to-end check of the laya service over LingoFuse, no Pascal involved.

Start the service first (another console)::

    python -m layaservice --endpoint ipc:laya_service

then::

    python selftest_lf.py                       # default endpoint ipc:laya_service
    python selftest_lf.py --endpoint 127.0.0.1:9900 --skip-predict

Exit code 0 means every step answered with ``ok:true``. The script also prints
the per-step latency, because "the bridge works" and "the bridge is fast enough
for a desktop UI" are two different claims.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "py")))

QUESTIONS = {
    "department": {
        "type": "choice",
        "instructions": "Which department should handle this?",
        "criteria": {
            "billing": "invoices, payments, refunds",
            "technical": "bugs, outages, system errors",
            "other": "everything else",
        },
    },
    "churn_risk": {"type": "noul", "instructions": "Does the user threaten to cancel or leave?"},
}

STATE = "Our invoices are wrong again and nobody answers. Fix it today or we move to another vendor."


def call(client, api, payload, timeout_note=""):
    started = time.time()
    raw = client.call(api, payload)
    ms = (time.time() - started) * 1000.0
    if not isinstance(raw, dict):
        print("[FAIL] %-16s returned %r" % (api, raw))
        return None, ms
    if not raw.get("ok"):
        err = raw.get("error") or {}
        print("[FAIL] %-16s %s: %s" % (api, err.get("code"), err.get("message")))
        return raw, ms
    print("[ok]   %-16s %7.1f ms %s" % (api, ms, timeout_note))
    return raw, ms


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--endpoint", default="ipc:laya_service")
    ap.add_argument("--app", default="laya_service")
    ap.add_argument("--timeout", type=int, default=120000, help="per call, milliseconds")
    ap.add_argument("--skip-predict", action="store_true", help="protocol only, no model")
    args = ap.parse_args()

    from lingofuse import C4

    print("[connect] %s (app=%s)" % (args.endpoint, args.app))
    client = C4(args.app, args.endpoint, timeout=args.timeout)

    failures = 0

    resp, _ = call(client, "laya.echo", {"hello": "world", "n": 42})
    if not resp or resp.get("data", {}).get("echo", {}).get("hello") != "world":
        failures += 1

    resp, _ = call(client, "laya.health", {})
    if resp:
        data = resp.get("data") or {}
        print("        checkpoints=%s loaded=%s liveness=%s clients=%d"
              % (data.get("checkpoints"), data.get("loaded"), data.get("liveness_probe"),
                 len(data.get("clients") or [])))
        if not data.get("checkpoints"):
            failures += 1

    resp, _ = call(client, "laya.catalog", {})
    if resp:
        data = resp.get("data") or {}
        print("        presets=%s types=%s" % (sorted((data.get("presets") or {}).keys()), data.get("question_types")))
        if not data.get("presets"):
            failures += 1

    resp, _ = call(client, "laya.route", {"state": STATE, "questions": QUESTIONS, "explain": True})
    if resp:
        data = resp.get("data") or {}
        print("        route: model=%s reason=%s" % (data.get("model"), (data.get("reason") or "")[:70]))
        if not data.get("model"):
            failures += 1

    if not args.skip_predict:
        resp, ms = call(client, "laya.predict", {"state": STATE, "questions": QUESTIONS},
                        "(first call also loads the checkpoint)")
        if resp:
            answers = (resp.get("data") or {}).get("answers") or {}
            dept = answers.get("department") or {}
            print("        department=%s p=%.3f churn=%.3f"
                  % (dept.get("choice"), float(dept.get("answer_confidence") or 0.0),
                     float((answers.get("churn_risk") or {}).get("noul") or 0.0)))
            if not dept.get("choice"):
                failures += 1

        resp, ms = call(client, "laya.predict", {"state": STATE, "questions": QUESTIONS}, "(warm)")
        if ms > 5000:
            print("        [warn] warm predict slower than 5 s, check the CPU budget")

    print("[done] %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
