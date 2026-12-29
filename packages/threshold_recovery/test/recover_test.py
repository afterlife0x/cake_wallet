#!/usr/bin/env python3
"""Recover files written by the SDK with tool/recover.py, which shares no code with it."""
from base64 import b64decode
import hashlib
import json
from pathlib import Path
import random
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / 'tool'))
from recover import divide, multiply, recover  # noqa: E402


def change(file, offset, value):
    """Another byte at the offset, with a correct checksum."""
    body = bytearray(file[:-32])
    body[offset] = value
    covered = body if body[0] == 2 else body[:4] + body[6:]
    return bytes(body) + hashlib.sha256(covered).digest()


def cancelling():
    """Three good files of 3-of-9 and two forged ones that cancel out at x = 0."""
    first, everything = [1, 4, 2], [1, 4, 2, 3, 5]

    def file(index, change):
        points = bytes(7 ^ multiply(9, index) ^ multiply(5, multiply(index, index)) ^ c for c in change)
        head = bytes([1, index, 3, 9])
        return head + bytes(2) + points + hashlib.sha256(head + points).digest()

    def pull(index):
        """How much more a change of this file moves one result than the other."""
        total = 0
        for group in (first, everything):
            weight = 1
            for other in group:
                if other != index:
                    weight = multiply(weight, divide(other, other ^ index))
            total ^= weight
        return total

    one = bytes(range(1, 33))
    two = bytes(divide(multiply(pull(1), c), pull(4)) for c in one)
    return [file(1, one), file(4, two), *(file(i, bytes(32)) for i in (2, 3, 5))]


def expect_refusal(what, files):
    try:
        recover(files)
    except ValueError:
        return
    raise SystemExit(f'Accepted: {what}')


def main():
    expect_refusal('forgeries that cancel out', cancelling())
    printed = subprocess.run(['dart', 'test/print_shares.dart'], cwd=ROOT, check=True,
                             stdout=subprocess.PIPE, text=True).stdout
    pick = random.Random(1)
    recovered = 0
    for backup in json.loads(printed):
        key = b64decode(backup['secret'])
        files = [b64decode(file) for file in backup['files']]
        sets = [pick.sample(files, backup['threshold']) for _ in range(3)]
        for chosen in [*sets, files, files + files[:1]]:
            if recover(chosen) != key:
                raise SystemExit('Wrong key')
            recovered += 1
        first, *rest = sets[0]
        forged = change(first, -1, first[-33] ^ 1)
        expect_refusal('too few files', rest)
        expect_refusal('the same file twice', rest + rest[:1])
        expect_refusal('a damaged file', [first[:-33] + bytes([first[-33] ^ 1]) + first[-32:], *rest])
        expect_refusal('a truncated file', [first[:-1], *rest])
        expect_refusal('index 0', [change(first, 1, 0), *rest])
        if len(files) < 255:
            expect_refusal('an impossible index', [change(first, 1, len(files) + 1), *rest])
        expect_refusal('two versions of a share', [first, *rest, forged])
        if first[0] == 2:
            expect_refusal('a forged file', [forged, *rest])
            expect_refusal('another backup', [change(first, 4, first[4] ^ 1), *rest])
        elif len(files) > len(sets[0]):
            surplus = next(file for file in files if file not in sets[0])
            expect_refusal('a contradiction', [forged, *rest, surplus])
    print(f'PASS {recovered} recoveries without the SDK')


if __name__ == '__main__':
    main()
