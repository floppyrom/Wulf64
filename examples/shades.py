"""The character set the examples draw with: 16 multicolour shades, codes $40-$4f."""

from pathlib import Path

BAYER = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))


def level(shade, x, y):
    """The colour (0-3) of pixel x, y for a shade of 0 to 47: a 4 x 4 Bayer dither of two
    neighbouring colours."""
    return min(3, int(shade // 16) + (shade % 16 > BAYER[y % 4][x % 4]))


def write_shades(path, blank=False):
    """Writes the 16 characters, from all %00 to all %11; with blank one more, all %00."""
    out = bytearray()
    for k in range(16):
        for y in range(8):
            byte = 0
            for x in range(4):
                byte = byte << 2 | level(k * 48 // 15, x, y)
            out.append(byte)
    Path(path).write_bytes(out + bytes(8 if blank else 0))
    return path
