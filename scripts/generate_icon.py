#!/usr/bin/env python3
"""Generate the SenseHome app icon: 1024x1024 RGB PNG with no alpha channel.

Usage:
    python scripts/generate_icon.py [--out PATH] [--no-pillow]

Uses Pillow (2x supersampling + LANCZOS) when available and falls back to a
pure-stdlib rasterizer (zlib/struct/math) that produces the same artwork.
"""

import math
import os
import struct
import sys
import zlib

SIZE = 1024
SS = 2  # supersampling factor
N = SIZE * SS

GRADIENT_TOP = (0x7D, 0xF0, 0xB8)  # fresh light green
GRADIENT_BOTTOM = (0x18, 0xA0, 0x58)  # deep fresh green
WHITE = (255, 255, 255)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_OUT = os.path.join(
    ROOT, "App", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png"
)


def s(v):
    return v * SS


# ---------------------------------------------------------------------------
# Artwork geometry (all coordinates in 1024x1024 space)
# ---------------------------------------------------------------------------

HOUSE_PATH = [(252, 838), (252, 478), (512, 176), (772, 478), (772, 838)]
HOUSE_STROKE = 46

THERMO_TOP = (430, 520)
THERMO_BOTTOM = (430, 692)
THERMO_STEM_WIDTH = 36
THERMO_BULB = (430, 706, 48)

DROP_CX = 604
DROP_TIP_Y = 508
DROP_CENTER = (604, 686)
DROP_RADIUS = 64


def stroke_polyline(mask, pts, width, closed=False):
    r = width / 2.0
    n = len(pts)
    count = n if closed else n - 1
    for i in range(count):
        x1, y1 = pts[i]
        x2, y2 = pts[(i + 1) % n]
        dx, dy = x2 - x1, y2 - y1
        length = math.hypot(dx, dy)
        if length > 0.0:
            nx, ny = -dy / length * r, dx / length * r
            mask.fill_polygon(
                [
                    (s(x1 + nx), s(y1 + ny)),
                    (s(x2 + nx), s(y2 + ny)),
                    (s(x2 - nx), s(y2 - ny)),
                    (s(x1 - nx), s(y1 - ny)),
                ]
            )
        mask.fill_circle(s(x1), s(y1), s(r))
        mask.fill_circle(s(x2), s(y2), s(r))


def fill_capsule(mask, p1, p2, width):
    r = width / 2.0
    x1, y1 = p1
    x2, y2 = p2
    dx, dy = x2 - x1, y2 - y1
    length = math.hypot(dx, dy)
    if length > 0.0:
        nx, ny = -dy / length * r, dx / length * r
        mask.fill_polygon(
            [
                (s(x1 + nx), s(y1 + ny)),
                (s(x2 + nx), s(y2 + ny)),
                (s(x2 - nx), s(y2 - ny)),
                (s(x1 - nx), s(y1 - ny)),
            ]
        )
    mask.fill_circle(s(x1), s(y1), s(r))
    mask.fill_circle(s(x2), s(y2), s(r))


def fill_drop(mask, cx, tip_y, cy, r, tip_r=7.0):
    """Teardrop: a circle with tangent lines converging to a rounded tip."""
    d = cy - tip_y
    # Raise the apex so the tip rounding circle stays tangent to both sides
    # and its topmost point lands exactly on tip_y.
    length = tip_r * d / r
    apex_y = tip_y - length + tip_r
    d2 = cy - apex_y
    phi = math.acos(r / d2)
    start = -math.pi / 2.0 + phi  # right tangent (angle from +x, y down)
    end = -math.pi / 2.0 - phi + 2.0 * math.pi  # left tangent, via bottom
    steps = 96
    arc = []
    for i in range(steps + 1):
        a = start + (end - start) * i / steps
        arc.append((s(cx + r * math.cos(a)), s(cy + r * math.sin(a))))
    mask.fill_polygon([(s(cx), s(apex_y))] + arc)
    mask.fill_circle(s(cx), s(apex_y + length), s(tip_r))


def _circle_mask(backend, cx, cy, r):
    mask = backend()
    mask.fill_circle(cx, cy, r)
    return mask


def build_masks(backend):
    house = backend()
    stroke_polyline(house, HOUSE_PATH, HOUSE_STROKE, closed=True)

    thermo = backend()
    fill_capsule(thermo, THERMO_TOP, THERMO_BOTTOM, THERMO_STEM_WIDTH)
    thermo.fill_circle(s(THERMO_BULB[0]), s(THERMO_BULB[1]), s(THERMO_BULB[2]))

    drop = backend()
    fill_drop(drop, DROP_CX, DROP_TIP_Y, DROP_CENTER[1], DROP_RADIUS)
    highlight = backend()
    highlight.fill_circle(s(580), s(674), s(13))
    highlight.subtract(_circle_mask(backend, s(588), s(667), s(12)))
    drop.subtract(highlight)

    return [(house, WHITE), (thermo, WHITE), (drop, WHITE)]


# ---------------------------------------------------------------------------
# Gradient background
# ---------------------------------------------------------------------------


def gradient_lut(n):
    denom = 2.0 * (n - 1)
    lut = []
    for k in range(2 * n - 1):
        t = k / denom
        lut.append(
            bytes(
                (
                    int(round(GRADIENT_TOP[0] + (GRADIENT_BOTTOM[0] - GRADIENT_TOP[0]) * t)),
                    int(round(GRADIENT_TOP[1] + (GRADIENT_BOTTOM[1] - GRADIENT_TOP[1]) * t)),
                    int(round(GRADIENT_TOP[2] + (GRADIENT_BOTTOM[2] - GRADIENT_TOP[2]) * t)),
                )
            )
        )
    return lut


def gradient_rows(n):
    lut = gradient_lut(n)
    return [bytearray(b"".join(lut[y : y + n])) for y in range(n)]


# ---------------------------------------------------------------------------
# Pillow backend
# ---------------------------------------------------------------------------


def render_with_pillow(out_path):
    from PIL import Image, ImageChops, ImageDraw

    class PillowMask:
        def __init__(self):
            self.img = Image.new("L", (N, N), 0)
            self.draw = ImageDraw.Draw(self.img)

        def fill_polygon(self, pts):
            self.draw.polygon(pts, fill=255)

        def fill_circle(self, cx, cy, r):
            self.draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=255)

        def union(self, other):
            self.img = ImageChops.lighter(self.img, other.img)
            self.draw = ImageDraw.Draw(self.img)

        def subtract(self, other):
            self.img = ImageChops.subtract(self.img, other.img)
            self.draw = ImageDraw.Draw(self.img)

    canvas = Image.new("RGB", (N, N))
    rows = gradient_rows(N)
    canvas.paste(Image.frombytes("RGB", (N, N), b"".join(bytes(r) for r in rows)), (0, 0))

    for mask, color in build_masks(PillowMask):
        canvas.paste(color, (0, 0), mask.img)

    icon = canvas.resize((SIZE, SIZE), Image.LANCZOS)
    assert icon.mode == "RGB" and icon.size == (SIZE, SIZE)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    icon.save(out_path, format="PNG", optimize=True)


# ---------------------------------------------------------------------------
# Pure-stdlib backend
# ---------------------------------------------------------------------------


class ByteMask:
    def __init__(self):
        self.n = N
        self.data = bytearray(N * N)
        self.bbox = None  # [x0, y0, x1, y1] inclusive

    def _touch(self, x0, y0, x1, y1):
        if self.bbox is None:
            self.bbox = [x0, y0, x1, y1]
        else:
            b = self.bbox
            if x0 < b[0]:
                b[0] = x0
            if y0 < b[1]:
                b[1] = y0
            if x1 > b[2]:
                b[2] = x1
            if y1 > b[3]:
                b[3] = y1

    def _span(self, y, a, b):
        n = self.n
        base = y * n
        self.data[base + a : base + b + 1] = b"\xff" * (b - a + 1)
        self._touch(a, y, b, y)

    def fill_polygon(self, pts):
        n = self.n
        ys = [p[1] for p in pts]
        y0 = max(0, int(math.floor(min(ys))))
        y1 = min(n - 1, int(math.ceil(max(ys))))
        m = len(pts)
        for y in range(y0, y1 + 1):
            yc = y + 0.5
            xs = []
            for i in range(m):
                x1, ya = pts[i]
                x2, yb = pts[(i + 1) % m]
                if (ya <= yc < yb) or (yb <= yc < ya):
                    xs.append(x1 + (yc - ya) * (x2 - x1) / (yb - ya))
            xs.sort()
            for k in range(0, len(xs) - 1, 2):
                a = max(0, int(math.ceil(xs[k] - 0.5)))
                b = min(n - 1, int(math.floor(xs[k + 1] - 0.5)))
                if b >= a:
                    self._span(y, a, b)

    def fill_circle(self, cx, cy, r):
        n = self.n
        r2 = r * r
        y0 = max(0, int(math.floor(cy - r)))
        y1 = min(n - 1, int(math.ceil(cy + r)))
        for y in range(y0, y1 + 1):
            dy = y + 0.5 - cy
            rem = r2 - dy * dy
            if rem <= 0.0:
                continue
            dx = math.sqrt(rem)
            a = max(0, int(math.ceil(cx - dx - 0.5)))
            b = min(n - 1, int(math.floor(cx + dx - 0.5)))
            if b >= a:
                self._span(y, a, b)

    def union(self, other):
        if other.bbox is None:
            return
        ox0, oy0, ox1, oy1 = other.bbox
        n = self.n
        sd, od = self.data, other.data
        for y in range(oy0, oy1 + 1):
            base = y * n
            for x in range(ox0, ox1 + 1):
                if od[base + x]:
                    sd[base + x] = 255
        self._touch(ox0, oy0, ox1, oy1)

    def subtract(self, other):
        if other.bbox is None or self.bbox is None:
            return
        ox0, oy0, ox1, oy1 = other.bbox
        sx0, sy0, sx1, sy1 = self.bbox
        x0, y0 = max(ox0, sx0), max(oy0, sy0)
        x1, y1 = min(ox1, sx1), min(oy1, sy1)
        if x1 < x0 or y1 < y0:
            return
        n = self.n
        sd, od = self.data, other.data
        for y in range(y0, y1 + 1):
            base = y * n
            for x in range(x0, x1 + 1):
                if od[base + x]:
                    sd[base + x] = 0


def downscale_mask(mask):
    """Box-filter a 2048x2048 0/255 mask down to 1024x1024 alpha values."""
    n = mask.n
    data = mask.data
    out = bytearray(SIZE * SIZE)
    if mask.bbox is None:
        return out, None
    x0, y0, x1, y1 = mask.bbox
    x0 &= ~1
    y0 &= ~1
    x1 = min(x1, n - 1)
    y1 = min(y1, n - 1)
    for y in range(y0, y1 + 1, 2):
        row_a = y * n
        row_b = (y + 1) * n
        out_base = (y >> 1) * SIZE
        for x in range(x0, x1 + 1, 2):
            total = (
                data[row_a + x]
                + data[row_a + x + 1]
                + data[row_b + x]
                + data[row_b + x + 1]
            )
            if total:
                out[out_base + (x >> 1)] = total >> 2
    return out, (x0 >> 1, y0 >> 1, x1 >> 1, y1 >> 1)


def composite_alpha(canvas, alpha, bbox, color):
    if bbox is None:
        return
    x0, y0, x1, y1 = bbox
    x1 = min(x1, SIZE - 1)
    y1 = min(y1, SIZE - 1)
    r, g, b = color
    for y in range(y0, y1 + 1):
        row = canvas[y]
        base = y * SIZE
        for x in range(x0, x1 + 1):
            a = alpha[base + x]
            if a == 0:
                continue
            ia = 255 - a
            i = x * 3
            row[i] = (r * a + row[i] * ia + 127) // 255
            row[i + 1] = (g * a + row[i + 1] * ia + 127) // 255
            row[i + 2] = (b * a + row[i + 2] * ia + 127) // 255


def write_png_rgb(path, width, height, rows):
    def chunk(tag, data):
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    raw = b"".join(b"\x00" + bytes(row) for row in rows)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)  # 8-bit RGB, no alpha
    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b"")
    )
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as fh:
        fh.write(png)


def render_with_stdlib(out_path):
    canvas = gradient_rows(SIZE)
    for mask, color in build_masks(ByteMask):
        alpha, bbox = downscale_mask(mask)
        composite_alpha(canvas, alpha, bbox, color)
    write_png_rgb(out_path, SIZE, SIZE, canvas)


# ---------------------------------------------------------------------------


def verify_png(path):
    with open(path, "rb") as fh:
        head = fh.read(33)
    if head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        raise SystemExit("Not a valid PNG file: %s" % path)
    width, height, depth, color_type = struct.unpack(">IIBB", head[16:26])
    if (width, height, depth, color_type) != (SIZE, SIZE, 8, 2):
        raise SystemExit(
            "Unexpected PNG header: %dx%d depth=%d color_type=%d (want %dx%d 8-bit RGB)"
            % (width, height, depth, color_type, SIZE, SIZE)
        )
    return width, height, depth, color_type


def main(argv):
    out_path = DEFAULT_OUT
    force_stdlib = False
    args = list(argv[1:])
    while args:
        arg = args.pop(0)
        if arg == "--out" and args:
            out_path = os.path.abspath(args.pop(0))
        elif arg == "--no-pillow":
            force_stdlib = True
        else:
            raise SystemExit("Unknown argument: %s" % arg)

    use_pillow = not force_stdlib
    if use_pillow:
        try:
            import PIL  # noqa: F401
        except ImportError:
            use_pillow = False

    if use_pillow:
        render_with_pillow(out_path)
    else:
        render_with_stdlib(out_path)

    width, height, depth, color_type = verify_png(out_path)
    print(
        "Generated %s (%dx%d, %d-bit, PNG color type %d = RGB, no alpha, renderer=%s)"
        % (out_path, width, height, depth, color_type, "pillow" if use_pillow else "stdlib")
    )


if __name__ == "__main__":
    main(sys.argv)
