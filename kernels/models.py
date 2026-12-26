"""What the ready-made drive programs compute (docs/ready-made.md), byte for byte: for each one a
function unit(frame, u, p, data) with the unit's bytes, p the frame's parameter bytes and data what
the program sent to the drives (an object, a texture). tests/ready compares the kernels with them."""

import math

SINE = [round(62 * math.sin(2 * math.pi * a / 256)) for a in range(256)]


def sin(a):
    return SINE[a & 0xFF]


def cos(a):
    return SINE[a + 64 & 0xFF]


def signed(b):
    return b - 256 if b > 127 else b


# ---- points3d, balls3d: points turned about three axes, with perspective

HIDDEN = 0xFF  # the y of a point off the 256 x 255 pixels


def matrix(ax, ay, az):
    """the rotation, 64 = 1.0, each product rounded down"""

    def m(p, q):
        return p * q >> 6

    sx, cx, sy, cy, sz, cz = sin(ax), cos(ax), sin(ay), cos(ay), sin(az), cos(az)
    a, b = m(sx, sy), m(cx, sy)
    return (
        (m(cy, cz), m(a, cz) - m(cx, sz), m(b, cz) + m(sx, sz)),
        (m(cy, sz), m(a, sz) + m(cx, cz), m(b, sz) - m(sx, cz)),
        (-sy, m(sx, cy), m(cx, cy)),
    )


def turned(rows, point):
    return [sum(m * c for m, c in zip(row, point)) >> 6 for row in rows]


def project(rows, point, size, x0, y0):
    """x, y and depth of a point on the screen"""
    x, y, z = turned(rows, point)
    scale = (160 + (z >> 1)) * size >> 8

    def place(v, middle):
        far = abs(v) * scale >> 7
        return middle + (-far if v < 0 else far)

    x, y = place(x, x0), place(y, y0)
    if not (0 <= x <= 255 and 0 <= y < HIDDEN):
        y = HIDDEN
    return bytes((x & 0xFF, y, z + 128))


def points(data):
    """the object: three signed bytes a point"""
    return [[signed(b) for b in data[i : i + 3]] for i in range(0, len(data), 3)]


def points3d(frame, u, p, data):
    """point u: x, y (255: hidden), depth (128: the middle, more is nearer)"""
    ax, ay, az, size, x0, y0 = p
    return project(matrix(ax, ay, az), points(data)[u], size, x0, y0)


def balls3d(frame, u, p, data):
    """the point that is u-th from the front: x, y, depth and its number"""
    ax, ay, az, size, x0, y0, count = p
    rows, all_points = matrix(ax, ay, az), points(data)[: p[6]]
    depth = [turned(rows, point)[2] for point in all_points]
    order = sorted(range(count), key=lambda i: (-depth[i], i))
    return project(rows, all_points[order[u]], size, x0, y0) + bytes((order[u],))


# ---- rotozoom: a texture turned and scaled, 80 x 50 points in 40 x 25 characters


def rotozoom(frame, u, p, data):
    """column u: 25 characters of 2 x 2 points, 2 bits each: top left, top right, bottom left,
    bottom right"""
    angle, zoom, x0, y0 = p
    step, side = cos(angle) * zoom, sin(angle) * zoom
    out = bytearray(25)
    for point in range(4):
        across, low = 2 * u - 40 + (point & 1), point >> 1
        base_u = (x0 << 8) + across * step - low * side >> 8
        base_v = (y0 << 8) + across * side + low * step >> 8
        for row in range(25):
            down = 2 * row - 25
            tu = base_u + (-down * side >> 8) & 0xFF
            tv = base_v + (down * step >> 8) & 0xFF
            out[row] |= data[tv & 0xF0 | tu >> 4] & 0xC0 >> 2 * point
    return bytes(out)


# ---- fractal: the Mandelbrot set, numbers with 12 bits after the point


def square(v):
    """v * v for 0 <= v < 2.0, without the low bits' own product"""
    high, low = v >> 6, v << 2 & 0xFF
    return high * high + (high * low >> 7)


def word(p, at):
    value = p[at] | p[at + 1] << 8
    return value - 65536 if value > 32767 else value


def wrap(v):
    return (v + 32768 & 0xFFFF) - 32768


def fractal(frame, u, p, data=None, rows=25):
    """column u: for each row how many steps its point takes to get out (0: it stays in)"""
    left, top, step, limit = word(p, 0), word(p, 2), word(p, 4), p[6]
    out = bytearray()
    cx = wrap(left + u * step)
    for row in range(rows):
        cy, x, y, steps = wrap(top + row * step), 0, 0, 0
        while True:
            if steps == limit:
                steps = 0
                break
            ax, ay = abs(x), abs(y)
            steps += 1
            if ax >= 0x2000 or ay >= 0x2000:
                break
            x2, y2 = square(ax), square(ay)
            if x2 + y2 >= 0x4000:
                break
            both = x2 + y2 - square(abs(ax - ay))  # 2 |x| |y|
            y = wrap((both if (x < 0) == (y < 0) else -both) + cy)
            x = wrap(x2 - y2 + cx)
        out.append(steps)
    return bytes(out)


# ---- particles: a fountain; where a particle is follows from its number and the frame

LIFE = 64  # frames


def mix(v):
    """a byte that looks random, out of a byte"""
    v ^= v << 3 & 0xFF
    v ^= v >> 5
    v ^= v << 4 & 0xFF
    return v


def particles(frame, u, p, data=None):
    """particle u: x, y (255: hidden) and its age (0-63)"""
    x0, y0, power, spread, gravity = p
    clock = (frame + (u * 37 & 0xFF)) & 0xFFFF
    age, life = clock & LIFE - 1, clock >> 6 & 0xFF
    first = mix(u * 29 + life * 73 + 1 & 0xFF)
    second = mix(first + 119 & 0xFF)
    side = signed(first)
    far = (abs(side) * spread >> 8) * age >> 6
    x = x0 - far if side < 0 else x0 + far
    up = max(0, power - (second & 0x1F))
    y = y0 - (up * age >> 5) + (gravity * (age * age >> 6) >> 5)
    if not (0 <= x <= 255 and 0 <= y < HIDDEN):
        y = HIDDEN
    return bytes((x & 0xFF, y, age))
