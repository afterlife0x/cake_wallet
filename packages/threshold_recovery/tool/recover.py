#!/usr/bin/env python3
"""Recover a key from share files without the SDK, using only Python's library.

For emergencies, and as an independent check of docs/format.md. It prints the
key, so use it on a computer that stays offline and is wiped afterwards. It
cannot tell whose key it is: derive the address and compare it with yours.

    python3 tool/recover.py share-1 share-2 ...
"""
import hashlib
from pathlib import Path
import sys

# Powers of the generator 3, modulo x^8 + x^4 + x^3 + x + 1.
POWERS = [1]
while len(POWERS) < 255:
    last = POWERS[-1]
    POWERS.append(last ^ (last << 1) ^ (0x11b if last > 127 else 0))
LOGARITHMS = {value: power for power, value in enumerate(POWERS)}


def multiply(a, b):
    return POWERS[(LOGARITHMS[a] + LOGARITHMS[b]) % 255] if a and b else 0


def divide(a, b):
    return POWERS[(LOGARITHMS[a] - LOGARITHMS[b]) % 255] if a else 0


def parse(file):
    """Return what the whole backup has in common, the threshold, x and y."""
    if len(file) < 70 or file[0] not in (1, 2):
        raise ValueError('Not a share file')
    start, size = (6, 32) if file[0] == 1 else (22, 97)
    end = start + int.from_bytes(file[start - 2:start], 'big')
    points, checksum = file[end:end + size], file[end + size:]
    covered = file[:4] + file[6:end + size] if file[0] == 1 else file[:end + size]
    if hashlib.sha256(covered).digest() != checksum:
        raise ValueError('Damaged share file')
    file[start:end].decode()  # Raises a ValueError unless it is UTF-8.
    index, threshold, total = file[1:4]
    # A share with index 0 would decide the key by itself.
    if not (2 <= threshold <= total and 1 <= index <= total):
        raise ValueError('Impossible share file')
    return file[:1] + b'\0' + file[2:end], threshold, index, points


def unmask(seed, data):
    stream = b''.join(hashlib.sha256(seed + bytes([0, 0, 0, i])).digest() for i in range(3))
    return bytes(a ^ b for a, b in zip(data, stream))


def interpolate(points, at=0):
    """The value at one place of the polynomials through the points."""
    result = bytearray(len(next(iter(points.values()))))
    for x, ys in points.items():
        weight = 1
        for other in points:
            if other != x:
                weight = multiply(weight, divide(other ^ at, other ^ x))
        for i, y in enumerate(ys):
            result[i] ^= multiply(weight, y)
    return bytes(result)


def recover(files):
    shares = [parse(file) for file in files]
    context, threshold = shares[0][:2]
    points = {}
    for other, _, x, y in shares:
        if other != context:
            raise ValueError('The files belong to different backups')
        if points.setdefault(x, y) != y:
            raise ValueError('Two files claim to be the same share')
    if len(points) < threshold:
        raise ValueError(f'Need {threshold} different shares, got {len(points)}')
    chosen = dict(list(points.items())[:threshold])
    # Forged shares can cancel out at 0, so compare each one at its own place.
    if any(interpolate(chosen, x) != y for x, y in points.items()):
        raise ValueError('The shares contradict each other')
    payload = interpolate(chosen)
    if context[0] == 1:
        return payload
    seed = unmask(payload[32:], payload[:32])
    body = unmask(seed, payload[32:])
    if body[:33] != hashlib.sha256(context).digest() + b'\1':
        raise ValueError('The shares do not fit together')
    return body[33:]


if __name__ == '__main__':
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    print(recover([Path(name).read_bytes() for name in sys.argv[1:]]).hex())
