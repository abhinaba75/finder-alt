#!/usr/bin/env python3
"""Draws the Aster app icon and packs it as Packaging/AppIcon.icns.

Uses only the Python standard library. Shapes are signed-distance fields, so
the same drawing code renders every icon size crisply.
"""

import math
import struct
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT_ICNS = ROOT / "Packaging" / "AppIcon.icns"
OUT_PREVIEW = ROOT / "Packaging" / "AppIcon-512.png"


def clamp(v, lo=0.0, hi=1.0):
    return lo if v < lo else hi if v > hi else v


def smoothstep(a, b, x):
    t = clamp((x - a) / (b - a))
    return t * t * (3.0 - 2.0 * t)


def mix(a, b, t):
    return a + (b - a) * t


def mix_rgb(c0, c1, t):
    return (
        c0[0] + (c1[0] - c0[0]) * t,
        c0[1] + (c1[1] - c0[1]) * t,
        c0[2] + (c1[2] - c0[2]) * t,
    )


def sd_round_box(px, py, cx, cy, hw, hh, r):
    qx = abs(px - cx) - (hw - r)
    qy = abs(py - cy) - (hh - r)
    ax = qx if qx > 0.0 else 0.0
    ay = qy if qy > 0.0 else 0.0
    return math.hypot(ax, ay) + min(max(qx, qy), 0.0) - r


def sd_segment(px, py, ax, ay, bx, by):
    pax = px - ax
    pay = py - ay
    bax = bx - ax
    bay = by - ay
    denom = bax * bax + bay * bay
    h = clamp((pax * bax + pay * bay) / denom) if denom > 0.0 else 0.0
    return math.hypot(pax - bax * h, pay - bay * h)


# Asterisk spokes, all through the centre, drawn as round-ended bars.
ASTER_CX, ASTER_CY = 512.0, 574.0
ASTER_LEN = 104.0
ASTER_HALF_WIDTH = 19.0
SPOKES = []
for _angle in (0.0, 60.0, 120.0):
    _rad = math.radians(_angle)
    _dx = math.cos(_rad) * ASTER_LEN
    _dy = math.sin(_rad) * ASTER_LEN
    SPOKES.append((ASTER_CX - _dx, ASTER_CY - _dy, ASTER_CX + _dx, ASTER_CY + _dy))


def over(dst, src_rgb, src_a):
    """Alpha-composite straight RGB over premultiplied dst = [r, g, b, a]."""
    if src_a <= 0.0:
        return
    da = dst[3]
    if da <= 0.0:
        dst[0] = src_rgb[0]
        dst[1] = src_rgb[1]
        dst[2] = src_rgb[2]
        dst[3] = src_a
        return
    out_a = src_a + da * (1.0 - src_a)
    w_src = src_a / out_a
    w_dst = (da * (1.0 - src_a)) / out_a
    dst[0] = src_rgb[0] * w_src + dst[0] * w_dst
    dst[1] = src_rgb[1] * w_src + dst[1] * w_dst
    dst[2] = src_rgb[2] * w_src + dst[2] * w_dst
    dst[3] = out_a


def render(size):
    """Returns RGBA bytes for one square icon at `size` pixels."""
    scale = size / 1024.0
    buf = bytearray(size * size * 4)

    top_blue = (64, 158, 255)
    mid_blue = (28, 108, 242)
    bot_blue = (17, 52, 186)
    back_top = (236, 244, 255)
    back_bottom = (186, 214, 255)
    front_top = (255, 255, 255)
    front_bottom = (225, 237, 255)
    mark_top = (40, 136, 255)
    mark_bottom = (17, 66, 204)

    body_cx, body_cy, body_h = 512.0, 512.0, 412.0
    body_r = 185.4

    idx = 0
    for iy in range(size):
        y = (iy + 0.5) / scale
        for ix in range(size):
            x = (ix + 0.5) / scale
            px = [0.0, 0.0, 0.0, 0.0]

            d_body = sd_round_box(x, y, body_cx, body_cy, body_h, body_h, body_r)

            # Soft drop shadow under the icon body.
            if y > 160.0:
                d_shadow = sd_round_box(x, y, body_cx, body_cy + 16.0, body_h, body_h, body_r)
                if d_shadow < 110.0:
                    falloff = math.exp(-((max(d_shadow, 0.0) / 30.0) ** 2))
                    # Fade the shadow out near the top so the upper edge stays clean.
                    top_fade = smoothstep(160.0, 440.0, y)
                    over(px, (4, 10, 30), 0.34 * falloff * top_fade)

            # Rounded-square body with a diagonal blue gradient.
            body_cov = clamp(0.5 - d_body * scale)
            if body_cov > 0.0:
                vertical = clamp((y - 100.0) / 824.0)
                diagonal = clamp(vertical * 0.78 + ((x - 100.0) / 824.0) * 0.22)
                if diagonal < 0.55:
                    base = mix_rgb(top_blue, mid_blue, smoothstep(0.0, 0.55, diagonal))
                else:
                    base = mix_rgb(mid_blue, bot_blue, smoothstep(0.55, 1.0, diagonal))

                # Soft light from the upper left.
                glow = 0.30 * math.exp(-(((x - 315.0) / 310.0) ** 2 + ((y - 225.0) / 245.0) ** 2))
                base = (mix(base[0], 255.0, glow), mix(base[1], 255.0, glow), mix(base[2], 255.0, glow))

                # Gentle depth toward the lower right.
                shade = 0.20 * smoothstep(520.0, 1010.0, (x + y) * 0.5)
                base = (base[0] * (1.0 - shade), base[1] * (1.0 - shade), base[2] * (1.0 - shade))

                over(px, base, body_cov)

                # Thin highlight along the top rim.
                if y < 430.0:
                    rim = clamp(0.5 - (abs(d_body + 3.5) - 1.3) * scale)
                    topness = clamp((360.0 - y) / 260.0)
                    over(px, (255, 255, 255), 0.34 * rim * topness * body_cov)

            # Folder silhouette shadow on the body.
            back_d = sd_round_box(x, y, 512.0, 550.0, 280.0, 210.0, 46.0)
            tab_d = sd_round_box(x, y, 364.0, 338.0, 132.0, 62.0, 40.0)
            front_d = sd_round_box(x, y, 512.0, 580.0, 284.0, 192.0, 48.0)
            folder_d = min(back_d, tab_d, front_d)
            if folder_d < 55.0 and body_cov > 0.0:
                d_fshadow = min(
                    sd_round_box(x, y, 512.0, 550.0 + 14.0, 280.0, 210.0, 46.0),
                    sd_round_box(x, y, 364.0, 338.0 + 14.0, 132.0, 62.0, 40.0),
                    sd_round_box(x, y, 512.0, 580.0 + 14.0, 284.0, 192.0, 48.0),
                )
                if d_fshadow < 60.0:
                    fall = math.exp(-((max(d_fshadow, 0.0) / 16.0) ** 2))
                    over(px, (8, 34, 100), 0.30 * fall * body_cov)

            # Folder back panel and tab.
            back_union = min(back_d, tab_d)
            back_cov = clamp(0.5 - back_union * scale)
            if back_cov > 0.0:
                t = clamp((y - 278.0) / 494.0)
                over(px, mix_rgb(back_top, back_bottom, t), back_cov)

            # Folder front panel.
            front_cov = clamp(0.5 - front_d * scale)
            if front_cov > 0.0:
                t = clamp((y - 388.0) / 384.0)
                color = mix_rgb(front_top, front_bottom, t)
                # Faint highlight at the very top of the flap.
                edge = 0.35 * math.exp(-(((y - 392.0) / 9.0) ** 2))
                color = (mix(color[0], 255.0, edge), mix(color[1], 255.0, edge), mix(color[2], 255.0, edge))
                over(px, color, front_cov)

            # Asterisk mark on the front panel.
            if 380.0 < y < 770.0 and 330.0 < x < 700.0:
                aster_d = 1e9
                for (ax, ay, bx, by) in SPOKES:
                    d = sd_segment(x, y, ax, ay, bx, by) - ASTER_HALF_WIDTH
                    if d < aster_d:
                        aster_d = d
                aster_cov = clamp(0.5 - aster_d * scale) * front_cov
                if aster_cov > 0.0:
                    t = clamp((y - (ASTER_CY - ASTER_LEN)) / (ASTER_LEN * 2.0))
                    color = mix_rgb(mark_top, mark_bottom, smoothstep(0.0, 1.0, t))
                    over(px, color, aster_cov)

            buf[idx] = int(clamp(px[0] + 0.5, 0.0, 255.0))
            buf[idx + 1] = int(clamp(px[1] + 0.5, 0.0, 255.0))
            buf[idx + 2] = int(clamp(px[2] + 0.5, 0.0, 255.0))
            buf[idx + 3] = int(clamp(px[3] * 255.0 + 0.5, 0.0, 255.0))
            idx += 4
    return bytes(buf)


def png_chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def png_bytes(size, rgba):
    stride = size * 4
    raw = bytearray()
    for y in range(size):
        raw.append(0)
        raw += rgba[y * stride:(y + 1) * stride]
    header = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + png_chunk(b"IHDR", header)
        + png_chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + png_chunk(b"IEND", b"")
    )


def main():
    rendered = {}

    def get_png(size):
        if size not in rendered:
            print(f"Rendering {size}x{size}...", flush=True)
            rendered[size] = png_bytes(size, render(size))
        return rendered[size]

    # icp4..icp6 are 16/32/64 point @1x; ic11/ic12 are 16/32 point @2x.
    # ic07..ic10 are the 128, 256, 512 and 1024 pixel representations.
    # ic13/ic14 are the 128/256 point @2x (256/512 pixel) variants.
    entries = [
        (b"icp4", 16),
        (b"icp5", 32),
        (b"icp6", 64),
        (b"ic07", 128),
        (b"ic08", 256),
        (b"ic09", 512),
        (b"ic10", 1024),
        (b"ic11", 32),
        (b"ic12", 64),
        (b"ic13", 256),
        (b"ic14", 512),
    ]
    chunks = bytearray()
    for kind, size in entries:
        data = get_png(size)
        chunks += kind + struct.pack(">I", len(data) + 8) + data

    icns = b"icns" + struct.pack(">I", len(chunks) + 8) + bytes(chunks)
    OUT_ICNS.parent.mkdir(parents=True, exist_ok=True)
    OUT_ICNS.write_bytes(icns)
    OUT_PREVIEW.write_bytes(get_png(512))
    print(f"Wrote {OUT_ICNS} ({len(icns)} bytes)")
    print(f"Wrote {OUT_PREVIEW}")


if __name__ == "__main__":
    main()
