"""Smoke-test the laya LingoFuse service with the Python client.

Usage:
    C:\\Python314\\python.exe lf_smoke.py [--endpoint ipc:laya_service] [--predict]

The client here is the one U:\\laya ships, so a pass proves the native service
speaks the same envelope the Python service does.
"""
from __future__ import annotations

import argparse
import json
import sys
import time

sys.path.insert(0, r"U:\laya")

from vendor.lingofuse.client import C4  # noqa: E402


def show(title: str, payload: object) -> None:
    print(f"--- {title} ---")
    print(json.dumps(payload, indent=2, ensure_ascii=False)[:1500])


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--endpoint", default="ipc:laya_service")
    # The first C4 argument is the *target* app name, i.e. the service's own
    # app name, not a client label.
    ap.add_argument("--app", default="laya_service")
    ap.add_argument("--predict", action="store_true")
    args = ap.parse_args()

    t0 = time.time()
    c4 = C4(args.app, args.endpoint, timeout=180000)
    print(f"connected in {int((time.time() - t0) * 1000)} ms")

    health = c4.json_call("laya.health", {})
    show("health", health)

    show("ping", c4.json_call("laya.ping", {}))
    show("catalog", c4.json_call("laya.catalog", {}))

    if args.predict:
        # The question schema is the one laya::agent consumes: every entry needs
        # "type", "instructions" and "criteria" (choice/score are lists, noul is
        # optional and means yes/no against the instructions).
        payload = {
            "state": "客户投诉：订单 7781 已付款三天仍未发货，要求今天给出明确答复。",
            "questions": {
                "urgency": {
                    "type": "choice",
                    "instructions": "客户希望多快拿到处理结果",
                    "criteria": ["immediate", "same_day", "this_week", "no_rush"],
                },
                "sentiment": {
                    "type": "score",
                    "instructions": "客户情绪有多负面",
                    "criteria": ["calm", "mild", "angry", "furious"],
                },
                "refund": {
                    "type": "noul",
                    "instructions": "客户要求退款",
                },
            },
        }
        t1 = time.time()
        result = c4.json_call("laya.predict", payload)
        print(f"predict answered in {int((time.time() - t1) * 1000)} ms")
        show("predict", result)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
