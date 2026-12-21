"""Compare two LAYA_TRACE_DIR captures tensor by tensor.

Each trace is a flat float32 dump named after the graph tensor. Two runs that
should be the same computation are compared by count of differing values and the
largest absolute difference, printed in graph order (lexicographic on the name,
which follows the layer order closely enough to spot the first divergence).

Usage:
    python compare_traces.py A B [--limit 30]
"""
from __future__ import annotations

import argparse
import array
import pathlib
import sys


def load(path: pathlib.Path) -> array.array:
    data = array.array("f")
    with open(path, "rb") as handle:
        data.frombytes(handle.read())
    return data


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("left")
    ap.add_argument("right")
    ap.add_argument("--limit", type=int, default=25)
    args = ap.parse_args()

    left = pathlib.Path(args.left)
    right = pathlib.Path(args.right)
    names = sorted(p.name for p in left.glob("*.f32"))
    shown = 0
    identical = 0
    for name in names:
        other = right / name
        if not other.exists():
            print(f"{name:52s} missing on the right")
            continue
        a = load(left / name)
        b = load(other)
        if len(a) != len(b):
            print(f"{name:52s} length {len(a)} vs {len(b)}")
            continue
        worst = 0.0
        changed = 0
        for x, y in zip(a, b):
            d = abs(x - y)
            if d != 0.0:
                changed += 1
                if d > worst:
                    worst = d
        if changed == 0:
            identical += 1
            continue
        if shown < args.limit:
            print(f"{name:52s} changed {changed:8d}/{len(a):8d}  max|d|={worst:.6g}")
            shown += 1

    print(f"\nidentical tensors: {identical}/{len(names)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
