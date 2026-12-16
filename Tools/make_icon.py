#!/usr/bin/env python3
"""生成 App 图标（1024x1024 PNG 一套 -> icns）。纯标准库，无依赖。"""
import os, sys, math, zlib, struct

SIZE = 1024
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "Resources", "AppIcon_1024.png")

# 二维码示意图案：21x21 模块网格（3 个定位角 + 伪随机数据）
GRID = 21

def in_finder(x, y):
    """三个定位图案所在区域（左上/右上/左下）"""
    for ox, oy in ((0, 0), (GRID - 7, 0), (0, GRID - 7)):
        if ox <= x < ox + 7 and oy <= y < oy + 7:
            lx, ly = x - ox, y - oy
            outer = lx in (0, 6) or ly in (0, 6)
            inner = 2 <= lx <= 4 and 2 <= ly <= 4
            if outer or inner:
                return 1
            return 0
    return -1  # 不属于定位图案

def fake_data(x, y):
    """确定性伪随机，做出二维码数据区的观感"""
    v = (x * 73856093) ^ (y * 19349663) ^ ((x + y) * 83492791)
    v = (v >> 3) & 0xFFFF
    return 1 if (v * 2654435761) % 100 < 46 else 0

def module_on(x, y):
    f = in_finder(x, y)
    if f >= 0:
        return f
    # 定时图案
    if y == 6 or x == 6:
        return 1 if (x % 2 == 0) else 0
    return fake_data(x, y)

def rounded_rect_mask(px, py, w, h, r):
    """返回该像素在圆角矩形内的覆盖率（简化抗锯齿）"""
    # 计算到圆角矩形边界的距离
    cx = min(max(px, r), w - r)
    cy = min(max(py, r), h - r)
    dx, dy = px - cx, py - cy
    d = math.hypot(dx, dy)
    if px < 0 or py < 0 or px > w or py > h:
        return 0.0
    if d <= r:
        return 1.0
    return max(0.0, 1.0 - (d - r))

def build():
    w = h = SIZE
    px = bytearray(w * h * 4)

    margin = SIZE * 0.10          # 图标留白
    card = SIZE - 2 * margin      # 卡片边长
    radius = card * 0.225         # 圆角（接近 macOS Big Sur 风格）

    # 白色面板（含静区）+ 二维码模块区域
    panel_size = card * 0.72
    panel_origin = (SIZE - panel_size) / 2
    panel_radius = panel_size * 0.11
    qr_size = card * 0.56
    qr_origin = (SIZE - qr_size) / 2
    cell = qr_size / GRID

    for y in range(h):
        for x in range(w):
            i = (y * w + x) * 4

            # 卡片覆盖
            cov = rounded_rect_mask(x - margin, y - margin, card, card, radius)
            if cov <= 0:
                px[i:i+4] = b"\x00\x00\x00\x00"
                continue

            # 卡片渐变（蓝紫 -> 靛蓝）
            t = (y - margin) / card
            r0, g0, b0 = 88, 108, 255
            r1, g1, b1 = 126, 74, 232
            cr = int(r0 + (r1 - r0) * t)
            cg = int(g0 + (g1 - g0) * t)
            cb = int(b0 + (b1 - b0) * t)

            # 顶部高光
            gloss = max(0.0, 1.0 - (y - margin) / (card * 0.55)) * 0.16
            cr = int(min(255, cr + 255 * gloss))
            cg = int(min(255, cg + 255 * gloss))
            cb = int(min(255, cb + 255 * gloss))

            # 白色圆角面板
            pcov = rounded_rect_mask(x - panel_origin, y - panel_origin,
                                     panel_size, panel_size, panel_radius)
            if pcov > 0:
                cr = int(cr + (252 - cr) * pcov)
                cg = int(cg + (252 - cg) * pcov)
                cb = int(cb + (253 - cb) * pcov)

            # 二维码模块
            qx = (x - qr_origin) / cell
            qy = (y - qr_origin) / cell
            if 0 <= qx < GRID and 0 <= qy < GRID:
                mx, my = int(qx), int(qy)
                fx = qx - mx
                fy = qy - my
                # 模块内部留 5% 间隙
                if 0.05 < fx < 0.95 and 0.05 < fy < 0.95 and module_on(mx, my):
                    cr, cg, cb = 32, 36, 60

            # 边缘抗锯齿：用背景色混合
            if cov < 1.0:
                a = int(255 * cov)
                px[i]   = int(cr * cov)
                px[i+1] = int(cg * cov)
                px[i+2] = int(cb * cov)
                px[i+3] = a
            else:
                px[i], px[i+1], px[i+2], px[i+3] = cr, cg, cb, 255

    # 写 PNG（RGBA）
    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)
        raw += px[y*stride:(y+1)*stride]

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")

    with open(OUT, "wb") as f:
        f.write(png)
    print("wrote", OUT)

if __name__ == "__main__":
    build()
