#!/usr/bin/env python3
"""Decode or encode the vendor thermal .conf format (stdin/file -> stdout)."""
import argparse
import pathlib
import sys


def shift(text, direction):
    out = []
    for line in text.split("\n"):
        out.append("".join(
            chr(32 + (ord(c) - 32 + direction * (i % 10)) % 91) if 32 <= ord(c) <= 122 else c
            for i, c in enumerate(line)))
    return "\n".join(out)


def decode(text):
    return shift(text, -1)


def encode(text):
    return shift(text, 1)


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("action", choices=["decode", "encode"])
    ap.add_argument("file", nargs="?", type=pathlib.Path)
    args = ap.parse_args()
    raw = args.file.read_bytes() if args.file else sys.stdin.buffer.read()
    fn = decode if args.action == "decode" else encode
    sys.stdout.buffer.write(fn(raw.decode("latin-1")).encode("latin-1"))
