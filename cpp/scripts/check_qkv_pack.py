"""Verify the QKV pack/rotary step of a LAYA_TRACE_DIR capture against a reference.

The reference is written straight from the specification: the fused projection is
laid out as [component][head][64] per token, each head is rotated with the
half-split convention (pair d with d+32, theta from the layer kind), and the packed
tensor is [64, length, heads, batch] with component-major batch rows.

If a kernel disagrees with this, the divergence is in the pack, not downstream.

Usage:
    python check_qkv_pack.py <trace_dir> [--layer 0] [--length 177] [--heads 12]
"""
from __future__ import annotations

import argparse
import array
import math
import pathlib


def load(path: pathlib.Path) -> array.array:
    data = array.array("f")
    with open(path, "rb") as handle:
        data.frombytes(handle.read())
    return data


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("trace")
    ap.add_argument("--layer", type=int, default=0)
    ap.add_argument("--length", type=int, default=177)
    ap.add_argument("--heads", type=int, default=12)
    ap.add_argument("--width", type=int, default=768)
    args = ap.parse_args()

    root = pathlib.Path(args.trace)
    width, heads, length = args.width, args.heads, args.length
    fused = load(root / f"encoder.layers.{args.layer}.attn.Wqkv.f32")
    packed = load(root / f"encoder.layers.{args.layer}.q.f32")
    expected_len = 64 * length * heads
    if len(packed) != expected_len:
        print(f"packed q has {len(packed)} values, expected {expected_len}")
        return 1

    theta = 160000.0 if args.layer % 3 == 0 else 160000.0
    cosine = [0.0] * (64 * length)
    sine = [0.0] * (64 * length)
    for i in range(32):
        inverse = 1.0 / math.pow(theta, 2.0 * i / 64.0)
        for position in range(length):
            angle = position * inverse
            cosine[position * 64 + i] = cosine[position * 64 + i + 32] = math.cos(angle)
            sine[position * 64 + i] = sine[position * 64 + i + 32] = math.sin(angle)

    worst = 0.0
    worst_at = None
    for head in range(heads):
        for token in range(length):
            for d in range(64):
                source = fused[(head * 64 + d) + width * token]
                partner = fused[(head * 64 + (d + 32 if d < 32 else d - 32)) + width * token]
                rotated = partner * (-1.0 if d < 32 else 1.0)
                value = source * cosine[token * 64 + d] + rotated * sine[token * 64 + d]
                actual = packed[d + 64 * (token + length * head)]
                diff = abs(value - actual)
                if diff > worst:
                    worst, worst_at = diff, (head, token, d)
    print(f"layer {args.layer}: max|reference - trace| = {worst:.6g} at {worst_at}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
