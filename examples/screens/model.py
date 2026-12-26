"""The screens kernel's result in Python (kernel.s): the parameters the C64 sends for frame f, and
the screen codes of rows 0-23."""

import math

SIN = [round(31.5 + 31.5 * math.sin(2 * math.pi * i / 64)) for i in range(64)]
# the shades of screens.s's character set ($40 + 0 .. 15: black through two blues to white), the
# middle stretched for contrast
RAMP = [0x40 + s for s in (0, 0, 1, 3, 5, 7, 8, 10, 12, 14, 15, 15)]


def params(f):
    """screens.s: p0 = SIN[f & 63] / 4 (a sway the C64 computes), p1 = f * 2 & 63"""
    return SIN[f & 63] >> 2, (f * 2) & 63


def screen(f):
    """960 bytes: rows 0-23 of the screen that frame f fills"""
    p0, p1 = params(f)
    out = bytearray(960)
    for u in range(40):
        for r in range(24):
            v = SIN[(u * 4 + p0) & 63] + SIN[(r * 8 + p1) & 63] + SIN[(u * 2 - r * 2 + f * 3) & 63]
            out[r * 40 + u] = RAMP[v >> 4]
    return bytes(out)
