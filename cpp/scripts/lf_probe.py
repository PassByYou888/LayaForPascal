"""Send one fixed request to a running laya service and print the raw numbers.

Purpose: compare two service configurations bit by bit (CPU vs GPU, blocked GEMM
on vs off) on an identical payload. The demo UI only shows the winning label and a
rounded percentage, which is not enough to tell "same answer" from "same math".

Usage:
    python lf_probe.py [--endpoint ipc:laya_service] [--repeat 3]
"""
from __future__ import annotations

import argparse
import json
import sys
import time

sys.path.insert(0, r"U:\laya")

from vendor.lingofuse.client import C4  # noqa: E402

STATE = "客户投诉：订单 7781 已付款三天仍未发货，要求今天给出明确答复。"

QUESTIONS = {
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
    "refund": {"type": "noul", "instructions": "客户要求退款"},
}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--endpoint", default="ipc:laya_service")
    ap.add_argument("--app", default="laya_service")
    ap.add_argument("--repeat", type=int, default=1)
    args = ap.parse_args()

    c4 = C4(args.app, args.endpoint, timeout=180000)
    for run in range(args.repeat):
        started = time.time()
        result = c4.json_call("laya.predict", {"state": STATE, "questions": QUESTIONS})
        elapsed = int((time.time() - started) * 1000)
        print(f"--- run {run} in {elapsed} ms ---")
        print(json.dumps(result, ensure_ascii=False, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
