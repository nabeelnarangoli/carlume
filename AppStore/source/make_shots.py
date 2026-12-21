"""Draws Carlume's App Store screenshots (iPhone 6.9", 1320 x 2868) with Pillow.

Each slide: a headline on a dark navy background and an iPhone showing one app screen,
drawn to match the app's SwiftUI screens in dark mode.
"""
import math
import os
import sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT_W, OUT_H = 1320, 2868
SS = 2                       # draw at 2x, then shrink, for smooth edges
W, H = OUT_W * SS, OUT_H * SS
FONT_DIR = "/usr/share/fonts/opentype/inter/"
ICON = sys.argv[1]
OUT_DIR = sys.argv[2]

# iOS dark colours
BLACK = (0, 0, 0)
CARD = (28, 28, 30)
CARD2 = (44, 44, 46)
SEP = (56, 56, 58)
TXT = (255, 255, 255)
TXT2 = (152, 152, 159)
TXT3 = (99, 99, 102)
BLUE = (10, 132, 255)
GREEN = (48, 209, 88)
ORANGE = (255, 159, 10)
RED = (255, 69, 58)
YELLOW = (255, 214, 10)
TEAL = (64, 200, 224)
CYAN = (100, 210, 255)
INDIGO = (94, 92, 230)
NAVY1 = (14, 27, 52)
NAVY2 = (5, 9, 19)

_fonts = {}


def font(weight, px, display=False):
    key = (weight, px, display)
    if key not in _fonts:
        name = ("InterDisplay-" if display else "Inter-") + weight + ".otf"
        _fonts[key] = ImageFont.truetype(FONT_DIR + name, int(px))
    return _fonts[key]


# ---------------------------------------------------------------- slide frame

def background():
    import numpy as np
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    t = yy / H
    base = np.array(NAVY1, np.float32) * (1 - t[..., None]) + np.array(NAVY2, np.float32) * t[..., None]
    # soft cyan glow from the top right
    dist = np.sqrt((xx - W * 0.8) ** 2 + (yy + H * 0.05) ** 2) / (W * 0.9)
    g = np.clip(1 - dist, 0, 1) ** 2 * 0.55
    glow = np.array((40, 140, 200), np.float32)
    out = base * (1 - g[..., None]) + glow * g[..., None]
    return Image.fromarray(out.astype(np.uint8), "RGB")


def wrap(text, f, max_w, draw):
    words, lines, cur = text.split(), [], ""
    for w in words:
        t = (cur + " " + w).strip()
        if draw.textlength(t, font=f) <= max_w or not cur:
            cur = t
        else:
            lines.append(cur)
            cur = w
    lines.append(cur)
    return lines


def headline(img, title, sub):
    d = ImageDraw.Draw(img)
    f1 = font("Bold", 98 * SS, display=True)
    f2 = font("Medium", 44 * SS)
    y = 150 * SS
    for line in wrap(title, f1, (OUT_W - 150) * SS, d):
        d.text((W // 2, y), line, font=f1, fill=TXT, anchor="ma")
        y += 112 * SS
    y += 16 * SS
    for line in wrap(sub, f2, (OUT_W - 200) * SS, d):
        d.text((W // 2, y), line, font=f2, fill=(170, 186, 210), anchor="ma")
        y += 58 * SS


PHONE_W = 1020
PHONE_TOP = 540
BEZEL = 22
PHONE_H = 2244


def place_phone(img, screen):
    x0 = (OUT_W - PHONE_W) // 2 * SS
    y0 = PHONE_TOP * SS
    pw, ph = PHONE_W * SS, PHONE_H * SS
    # soft shadow
    sh = Image.new("L", (W, H), 0)
    ImageDraw.Draw(sh).rounded_rectangle((x0, y0 + 30 * SS, x0 + pw, y0 + ph + 30 * SS), 150 * SS, fill=170)
    sh = sh.filter(ImageFilter.GaussianBlur(40 * SS))
    img.paste(Image.new("RGB", (W, H), (0, 0, 0)), (0, 0), sh)
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((x0, y0, x0 + pw, y0 + ph), 150 * SS, fill=(38, 46, 62))
    d.rounded_rectangle((x0 + 4 * SS, y0 + 4 * SS, x0 + pw - 4 * SS, y0 + ph - 4 * SS), 146 * SS, fill=(14, 16, 22))
    sx, sy = x0 + BEZEL * SS, y0 + BEZEL * SS
    mask = Image.new("L", screen.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, screen.size[0] - 1, screen.size[1] - 1), 128 * SS, fill=255)
    img.paste(screen, (sx, sy), mask)
    # dynamic island
    iw, ih = 250 * SS, 74 * SS
    cx = W // 2
    d.rounded_rectangle((cx - iw // 2, sy + 28 * SS, cx + iw // 2, sy + 28 * SS + ih), ih // 2, fill=BLACK)


# ---------------------------------------------------------------- phone screen

SCREEN_W = (PHONE_W - 2 * BEZEL) * SS
SCREEN_H = (PHONE_H - 2 * BEZEL) * SS
PT = SCREEN_W / 393.0            # pixels per iOS point


class Screen:
    def __init__(self, bg=BLACK):
        self.img = Image.new("RGB", (SCREEN_W, SCREEN_H), bg)
        self.d = ImageDraw.Draw(self.img)
        self.h_pt = SCREEN_H / PT

    def p(self, v):
        return v * PT

    def rect(self, x, y, w, h, r=0, fill=None, outline=None, width=1):
        box = (self.p(x), self.p(y), self.p(x + w), self.p(y + h))
        if r:
            self.d.rounded_rectangle(box, self.p(r), fill=fill, outline=outline, width=int(self.p(width)) if outline else 0)
        else:
            self.d.rectangle(box, fill=fill, outline=outline, width=int(self.p(width)) if outline else 0)

    def circle(self, cx, cy, r, fill=None, outline=None, width=1):
        box = (self.p(cx - r), self.p(cy - r), self.p(cx + r), self.p(cy + r))
        self.d.ellipse(box, fill=fill, outline=outline, width=int(self.p(width)) if outline else 0)

    def line(self, pts, fill, width=1):
        self.d.line([(self.p(x), self.p(y)) for x, y in pts], fill=fill, width=max(1, int(self.p(width))), joint="curve")

    def arc(self, cx, cy, r, a0, a1, fill, width):
        box = (self.p(cx - r), self.p(cy - r), self.p(cx + r), self.p(cy + r))
        self.d.arc(box, a0, a1, fill=fill, width=int(self.p(width)))
        # round caps
        for a in (a0, a1):
            rad = math.radians(a)
            ex, ey = cx + (r - width / 2) * math.cos(rad), cy + (r - width / 2) * math.sin(rad)
            self.circle(ex, ey, width / 2, fill=fill)

    def text(self, x, y, s, size, weight="Regular", fill=TXT, anchor="la", display=False):
        f = font(weight, self.p(size), display)
        self.d.text((self.p(x), self.p(y)), s, font=f, fill=fill, anchor=anchor)

    def tw(self, s, size, weight="Regular"):
        return self.d.textlength(s, font=font(weight, self.p(size))) / PT

    def para(self, x, y, s, size, max_w, weight="Regular", fill=TXT, lh=1.3):
        f = font(weight, self.p(size))
        for line in wrap(s, f, self.p(max_w), self.d):
            self.d.text((self.p(x), self.p(y)), line, font=f, fill=fill)
            y += size * lh
        return y


def status_bar(s, time="11:16", dark_bg=True):
    s.text(52, 20, time, 17, "SemiBold")
    x = 300
    for i, hgt in enumerate((4, 6.5, 9, 11.5)):        # signal
        s.rect(x + i * 5, 32 - hgt, 3, hgt, 1, fill=TXT)
    cx, cy = 333, 33                                    # wifi
    for r in (11, 7.5):
        s.arc(cx, cy, r, 225, 315, TXT, 2.4)
    s.circle(cx, cy - 1.2, 1.8, fill=TXT)
    s.rect(350, 20, 24, 12, 3.5, outline=TXT3, width=1.2)   # battery
    s.rect(352, 22, 17, 8, 2, fill=TXT)
    s.rect(375, 24, 1.8, 4, 1, fill=TXT3)


def icon_gear(s, cx, cy, r, color):
    for i in range(8):
        a = math.radians(i * 45)
        s.line([(cx + r * 0.7 * math.cos(a), cy + r * 0.7 * math.sin(a)),
                (cx + r * 1.05 * math.cos(a), cy + r * 1.05 * math.sin(a))], color, 3.4)
    s.circle(cx, cy, r * 0.72, outline=color, width=2.2)
    s.circle(cx, cy, r * 0.3, outline=color, width=2)


def icon_grid(s, x, y, size, color):
    q = size * 0.42
    for dx in (0, size - q):
        for dy in (0, size - q):
            s.rect(x + dx, y + dy, q, q, 1.8, outline=color, width=1.8)


def nav_icons(s):
    icon_grid(s, 20, 62, 20, BLUE)
    icon_gear(s, 362, 72, 11, BLUE)


def large_title(s, t, y=104):
    s.text(16, y, t, 34, "Bold", display=True)


def tab_bar(s, active):
    y = s.h_pt - 84
    s.rect(0, y, 393, 84, fill=(18, 18, 20))
    s.rect(0, y, 393, 0.6, fill=SEP)
    names = ["Live", "3D car", "All data", "Codes", "Alerts"]
    for i, n in enumerate(names):
        cx = 39 + i * 78.75
        c = BLUE if i == active else TXT3
        iy = y + 18
        if i == 0:      # speedometer
            s.arc(cx, iy + 10, 11, 180, 360, c, 2.4)
            s.line([(cx, iy + 10), (cx + 6, iy + 3)], c, 2.4)
        elif i == 1:    # car side
            s.rect(cx - 13, iy + 6, 26, 8, 3, fill=c)
            s.rect(cx - 7, iy + 1, 14, 7, 3, fill=c)
            s.circle(cx - 7, iy + 15, 3.4, fill=(18, 18, 20), outline=c, width=1.8)
            s.circle(cx + 7, iy + 15, 3.4, fill=(18, 18, 20), outline=c, width=1.8)
        elif i == 2:    # list
            s.rect(cx - 12, iy, 24, 20, 3, outline=c, width=1.8)
            for k in range(3):
                s.circle(cx - 6, iy + 5 + k * 5, 1.2, fill=c)
                s.rect(cx - 3, iy + 4.3 + k * 5, 10, 1.6, fill=c)
        elif i == 3:    # triangle
            s.line([(cx, iy), (cx + 12, iy + 20), (cx - 12, iy + 20), (cx, iy)], c, 2)
            s.rect(cx - 1, iy + 6, 2, 8, 1, fill=c)
            s.circle(cx, iy + 16.5, 1.3, fill=c)
        else:           # bell
            s.arc(cx, iy + 9, 8, 180, 360, c, 2)
            s.line([(cx - 8, iy + 9), (cx - 9, iy + 17), (cx + 9, iy + 17), (cx + 8, iy + 9)], c, 2)
            s.circle(cx, iy + 20, 2, fill=c)
        s.text(cx, y + 42, n, 10, "Medium", c, anchor="ma")
    s.rect(130, s.h_pt - 9, 134, 5, 2.5, fill=TXT)       # home indicator


def chip(s, x, y, w, label, value, color, icon):
    s.rect(x, y, w, 34, 17, fill=CARD)
    if icon == "battery":
        s.rect(x + 12, y + 11, 20, 12, 2.5, outline=color, width=1.6)
        s.rect(x + 14, y + 13, 12, 8, 1, fill=color)
        s.rect(x + 32.5, y + 14.5, 2, 5, 1, fill=color)
    else:
        s.rect(x + 13, y + 9, 12, 17, 2, outline=color, width=1.6)
        s.rect(x + 15, y + 15, 8, 9, 1, fill=color)
        s.line([(x + 25, y + 12), (x + 30, y + 15), (x + 30, y + 24)], color, 1.6)
    s.text(x + 40, y + 9, value, 15, "SemiBold", color)


def card(s, x, y, w, h, alert=None):
    s.rect(x, y, w, h, 16, fill=CARD)
    if alert:
        s.rect(x, y, w, h, 16, outline=alert, width=2)


def dial(s, cx, cy, r, frac, tint, value, unit, label, red_from=None):
    s.arc(cx, cy, r, 135, 405, (50, 50, 54), 10)
    if red_from:
        s.d.arc((s.p(cx - r), s.p(cy - r), s.p(cx + r), s.p(cy + r)),
                135 + 270 * red_from, 405, fill=(110, 40, 40), width=int(s.p(10)))
    s.arc(cx, cy, r, 135, 135 + 270 * frac, tint, 10)
    a = math.radians(135 + 270 * frac)
    s.line([(cx, cy), (cx + (r - 16) * math.cos(a), cy + (r - 16) * math.sin(a))], TXT, 3)
    s.circle(cx, cy, 4.5, fill=TXT)
    s.text(cx, cy + 14, value, 26, "Bold", anchor="ma", display=True)
    s.text(cx, cy + 44, unit, 12, "Medium", TXT2, anchor="ma")
    s.text(cx, cy + r + 10, label, 14, "SemiBold", TXT2, anchor="ma")


def thermometer(s, x, y, h, frac, color):
    s.rect(x, y, 16, h, 8, fill=(46, 46, 50))
    fill_h = (h - 8) * frac
    s.rect(x + 3, y + h - fill_h - 4, 10, fill_h, 5, fill=color)
    s.circle(x + 8, y + h + 10, 14, fill=color)
    s.circle(x + 8, y + h + 10, 14, outline=(90, 90, 96), width=1.5)


def bar(s, x, y, w, frac, color, h=8):
    s.rect(x, y, w, h, h / 2, fill=(50, 50, 54))
    s.rect(x, y, max(h, w * frac), h, h / 2, fill=color)


def trim_bar(s, x, y, w, val, color):
    s.rect(x, y, w, 8, 4, fill=(50, 50, 54))
    mid = x + w / 2
    s.rect(mid - 0.5, y - 3, 1, 14, fill=TXT3)
    span = w / 2 * min(1, abs(val) / 25)
    if val >= 0:
        s.rect(mid, y, span, 8, 4, fill=color)
    else:
        s.rect(mid - span, y, span, 8, 4, fill=color)


# ---------------------------------------------------------------- screens

def header_chip(s, x, y, w, icon, color, value, caption, fill=None):
    s.rect(x, y, w, 54 if fill is None else 58, 12, fill=CARD)
    ix, iy = x + 10, y + 10
    if icon == "battery":
        s.rect(ix, iy + 2, 18, 11, 2.5, outline=color, width=1.5)
        s.rect(ix + 2, iy + 4, 11, 7, 1, fill=color)
        s.rect(ix + 18.5, iy + 5.5, 2, 4, 1, fill=color)
    elif icon == "fuel":
        s.rect(ix + 1, iy, 11, 16, 2, fill=color)
        s.rect(ix + 3, iy + 2, 7, 5, 1, fill=CARD)
        s.line([(ix + 12, iy + 3), (ix + 16, iy + 6), (ix + 16, iy + 14)], color, 1.5)
    else:   # wrench
        s.line([(ix + 2, iy + 15), (ix + 12, iy + 5)], color, 3)
        s.circle(ix + 14, iy + 3.5, 4.5, outline=color, width=2)
    s.text(x + 34, y + 9, value, 15, "SemiBold")
    s.text(x + 10, y + 32, caption, 11, "Regular", color if icon == "wrench" else TXT2)
    if fill is not None:
        bw = w - 20
        s.rect(x + 10, y + 49, bw, 4, 2, fill=(60, 60, 64))
        s.rect(x + 10, y + 49, max(4, bw * fill), 4, 2, fill=color)


def live_header(s, battery, battery_cap, fuel, fuel_cap, fuel_fill, odo, odo_cap, odo_fill, odo_color,
                status, status_color):
    status_bar(s)
    nav_icons(s)
    s.text(16, 98, "My Acadia", 34, "Bold", display=True)
    s.circle(22, 152, 4.5, fill=status_color)
    s.text(32, 143, status, 15, "Medium", TXT2)
    w = (361 - 16) / 3
    header_chip(s, 16, 174, w, "battery", GREEN, battery, battery_cap)
    header_chip(s, 16 + w + 8, 174, w, "fuel", ORANGE, fuel, fuel_cap, fuel_fill)
    header_chip(s, 16 + 2 * (w + 8), 174, w, "wrench", odo_color, odo, odo_cap, odo_fill)


def card_title(s, x, y, title, color, icon):
    ix, iy = x, y + 2
    if icon == "thermo":
        s.rect(ix + 3, iy, 6, 11, 3, outline=color, width=1.5)
        s.circle(ix + 6, iy + 13, 4, fill=color)
    elif icon == "wrench":
        s.line([(ix + 1, iy + 14), (ix + 10, iy + 5)], color, 2.6)
        s.circle(ix + 12, iy + 3.5, 4, outline=color, width=1.8)
    else:  # engine
        s.rect(ix, iy + 4, 16, 10, 2, outline=color, width=1.6)
        s.rect(ix + 4, iy + 1, 8, 3, 1, fill=color)
    s.text(x + 22, y, title, 15, "SemiBold", color)


def level_bar(s, x, y, h, frac, color, title, value):
    s.rect(x, y, 22, h, 11, fill=(50, 50, 54))
    s.rect(x, y + h * (1 - frac), 22, h * frac, 11, fill=color)
    s.text(x + 11, y + h + 6, value, 12, "Bold", anchor="ma")
    s.text(x + 11, y + h + 22, title, 10, "Regular", TXT2, anchor="ma")


def screen_live():
    s = Screen()
    live_header(s, "14.2 V", "Charging", "62%", "≈ 46 L", 0.62, "48,215 km", "Service in 1,785 km", 0.82,
                GREEN, "Connected · every second", GREEN)
    y = 248
    s.rect(16, y, 361, 196, 16, fill=CARD)
    dial(s, 107, y + 84, 62, 0.31, (191, 90, 242), "2,150", "rpm", "Engine speed", red_from=0.786)
    dial(s, 286, y + 84, 62, 0.38, BLUE, "84", "km/h", "Speed")
    y += 210
    card(s, 16, y, 173, 196)
    card_title(s, 30, y + 14, "Next service", GREEN, "wrench")
    s.text(30, y + 48, "1,785 km", 22, "Bold", display=True)
    s.rect(30, y + 84, 145, 6, 3, fill=(60, 60, 64))
    s.rect(30, y + 84, 145 * 0.82, 6, 3, fill=GREEN)
    s.text(30, y + 102, "To go", 13, "Bold", GREEN)
    s.text(30, y + 124, "At 50,000 km", 12, "Regular", TXT2)
    s.text(30, y + 142, "Or by 14 Mar 2027", 12, "Regular", TXT2)
    card(s, 204, y, 173, 196)
    card_title(s, 218, y + 14, "Coolant", GREEN, "thermo")
    thermometer(s, 222, y + 52, 84, 0.62, GREEN)
    s.text(258, y + 62, "92", 34, "Bold", display=True)
    s.text(258 + s.tw("92", 34, "Bold") + 3, y + 72, "°C", 12, "Regular", TXT2)
    s.text(258, y + 106, "Normal", 15, "Bold", GREEN)
    s.text(258, y + 128, "Warn 108° · stop 115°", 10.5, "Regular", TXT2)
    y += 210
    card(s, 16, y, 361, 196)
    card_title(s, 30, y + 14, "Engine", TEAL, "engine")
    level_bar(s, 40, y + 48, 80, 0.38, (191, 90, 242), "Load", "38%")
    level_bar(s, 100, y + 48, 80, 0.18, BLUE, "Throttle", "18%")
    cx, cy = 175, y + 80
    for k in range(4):
        a = math.radians(k * 90 + 20)
        s.d.ellipse((s.p(cx + 10 * math.cos(a) - 7), s.p(cy + 10 * math.sin(a) - 4),
                     s.p(cx + 10 * math.cos(a) + 7), s.p(cy + 10 * math.sin(a) + 4)), fill=TEAL)
    s.circle(cx, cy, 3.5, fill=CARD)
    s.text(cx, cy + 22, "11.2 g/s", 12, "Bold", anchor="ma")
    s.text(cx, cy + 38, "Air flow", 10, "Regular", TXT2, anchor="ma")
    tab_bar(s, 0)
    return s.img


def screen_codes():
    s = Screen()
    status_bar(s)
    s.text(16, 62, "Fault codes", 34, "Bold", display=True)
    y = 118
    s.rect(16, y, 361, 72, 12, fill=CARD)
    s.rect(32, y + 14, 22, 16, 4, fill=ORANGE)
    s.circle(37, y + 34, 3, fill=ORANGE)
    s.circle(49, y + 34, 3, fill=ORANGE)
    s.text(64, y + 13, "Check engine light", 17, "Regular")
    s.text(361, y + 13, "ON", 17, "Bold", RED, anchor="ra")
    s.text(32, y + 44, "Checked 11:14 PM, every 30 seconds while connected", 12, "Regular", TXT2)
    y += 92
    s.text(32, y, "STORED", 13, "Regular", TXT2)
    y += 22
    s.rect(16, y, 361, 196, 12, fill=CARD)
    s.text(32, y + 14, "P0128", 20, "Bold", display=True)
    s.rect(104, y + 15, 70, 22, 11, fill=(70, 46, 8))
    s.text(139, y + 18, "Medium", 12, "SemiBold", ORANGE, anchor="ma")
    yy = s.para(32, y + 48, "Coolant stays below thermostat temperature: thermostat likely stuck open",
                16, 330, "SemiBold")
    s.text(32, yy + 8, "What to do", 13, "SemiBold", TXT2)
    s.para(32, yy + 28, "Replace the thermostat soon and check the coolant level. A failing thermostat can stick closed next.",
           14, 330, "Regular", (210, 210, 215))
    y += 216
    s.text(32, y, "PENDING (EARLY WARNING)", 13, "Regular", TXT2)
    y += 22
    s.rect(16, y, 361, 108, 12, fill=CARD)
    s.text(32, y + 14, "P0171", 20, "Bold", display=True)
    s.rect(104, y + 15, 70, 22, 11, fill=(70, 46, 8))
    s.text(139, y + 18, "Medium", 12, "SemiBold", ORANGE, anchor="ma")
    s.para(32, y + 48, "Engine running lean (bank 1): too much air or too little fuel", 16, 330, "SemiBold")
    y += 128
    s.text(32, y, "FREEZE FRAME FOR P0128", 13, "Regular", TXT2)
    y += 22
    rows = [("Coolant temperature", "71 °C"), ("Engine speed", "1,850 rpm"), ("Vehicle speed", "64 km/h")]
    s.rect(16, y, 361, 44 * len(rows), 12, fill=CARD)
    for i, (k, v) in enumerate(rows):
        s.text(32, y + 12 + i * 44, k, 16)
        s.text(361, y + 12 + i * 44, v, 16, "Regular", TXT2, anchor="ra")
        if i:
            s.rect(32, y + i * 44, 345, 0.5, fill=SEP)
    tab_bar(s, 3)
    return s.img


def screen_lock(icon):
    s = Screen()
    top = Image.new("RGB", s.img.size, (20, 40, 78))
    bot = Image.new("RGB", s.img.size, (6, 10, 22))
    s.img.paste(Image.composite(bot, top, Image.linear_gradient("L").resize(s.img.size)))
    s.d = ImageDraw.Draw(s.img)
    status_bar(s)
    s.text(196.5, 70, "Sunday 20 December", 19, "SemiBold", (220, 228, 240), anchor="ma")
    s.text(196.5, 92, "11:16", 92, "SemiBold", (235, 240, 250), anchor="ma", display=True)
    ic = icon.resize((int(s.p(38)), int(s.p(38))), Image.LANCZOS)
    m = Image.new("L", ic.size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, ic.size[0] - 1, ic.size[1] - 1), int(s.p(9)), fill=255)

    def note(y, title, body, when, h):
        s.rect(10, y, 373, h, 22, fill=(52, 58, 72))
        s.img.paste(ic, (int(s.p(22)), int(s.p(y + 14))), m)
        s.text(72, y + 14, title, 15, "SemiBold")
        s.text(371, y + 14, when, 13, "Regular", (175, 182, 196), anchor="ra")
        yy = y + 34
        for part in body.split("\n\n"):
            yy = s.para(72, yy, part, 15, 296, "Regular", (232, 236, 244), 1.28) + 6
        return yy

    note(262, "My Acadia: urgent",
         "Engine overheating: coolant 116 °C\n\nWhat to do: Pull over safely and switch off. "
         "Don't open the radiator cap while hot. Check coolant once cool.", "now", 150)
    note(424, "My Acadia: warning",
         "Fault code P0128: Coolant stays below thermostat temperature: thermostat likely stuck open "
         "(severity: medium)", "4m ago", 130)
    note(566, "My Acadia: warning",
         "Battery not charging: 12.4 V with the engine running", "1h ago", 84)
    # flashlight / camera buttons
    for cx in (62, 331):
        s.circle(cx, s.h_pt - 80, 25, fill=(40, 46, 60))
    s.rect(54, s.h_pt - 92, 16, 24, 4, outline=TXT, width=2)
    s.rect(318, s.h_pt - 88, 26, 18, 4, outline=TXT, width=2)
    s.circle(331, s.h_pt - 79, 5, outline=TXT, width=2)
    s.rect(130, s.h_pt - 9, 134, 5, 2.5, fill=TXT)
    return s.img


def suv_outline(cx, base, L):
    """Side outline of an SUV, nose to the right, as (x, y) points in screen points."""
    u = L / 100.0
    pts = [(-50, -4), (-50, -26), (-47, -34), (-36, -36), (12, -36), (24, -22), (44, -18),
           (50, -14), (50, -4)]
    return [(cx + x * u, base + y * u) for x, y in pts]


def screen_3d():
    s = Screen()
    status_bar(s)
    s.text(196.5, 60, "My Acadia", 17, "SemiBold", anchor="ma")
    for i, (t, c) in enumerate([("2,150 rpm", CYAN), ("84 km/h", TEAL), ("Coolant 92 °C", GREEN)]):
        w = s.tw(t, 13, "SemiBold") + 24
        x = 16 + sum(s.tw(tt, 13, "SemiBold") + 32 for tt, _ in [("2,150 rpm", 0), ("84 km/h", 0), ("Coolant 92 °C", 0)][:i])
        s.rect(x, 92, w, 28, 14, fill=CARD)
        s.text(x + 12, 98, t, 13, "SemiBold", c)
    # scene
    sy0, sy1 = 132, 470
    scene = Image.new("RGB", (int(s.p(393)), int(s.p(sy1 - sy0))), (8, 14, 28))
    sd = ImageDraw.Draw(scene)
    g = Image.radial_gradient("L").resize(scene.size).point(lambda v: int(max(0, 255 - v) * 0.5))
    scene.paste(Image.new("RGB", scene.size, (30, 70, 120)), (0, 0), g)
    s.img.paste(scene, (0, int(s.p(sy0))))
    # floor grid ellipse
    for r in (150, 115, 80):
        s.d.ellipse((s.p(196 - r), s.p(392 - r * 0.18), s.p(196 + r), s.p(392 + r * 0.18)),
                    outline=(30, 70, 110), width=int(s.p(1)))
    base = 380
    body = suv_outline(196, base, 330)
    glow = Image.new("L", s.img.size, 0)
    gd = ImageDraw.Draw(glow)
    gd.polygon([(s.p(x), s.p(y)) for x, y in body], fill=90)
    glow = glow.filter(ImageFilter.GaussianBlur(s.p(10)))
    s.img.paste(Image.new("RGB", s.img.size, (40, 150, 220)), (0, 0), glow)
    s.d = ImageDraw.Draw(s.img)
    s.d.polygon([(s.p(x), s.p(y)) for x, y in body], fill=(16, 40, 72))
    s.line(body + [body[0]], (110, 215, 255), 2.2)
    # windows
    u = 3.3
    win = [(196 - 46 * u, base - 32 * u), (196 - 36 * u, base - 33 * u), (196 + 10 * u, base - 33 * u),
           (196 + 20 * u, base - 22 * u), (196 - 46 * u, base - 22 * u)]
    s.d.polygon([(s.p(x), s.p(y)) for x, y in win], fill=(30, 70, 115))
    s.line(win + [win[0]], (110, 215, 255), 1.2)
    s.line([(196 - 14 * u, base - 33 * u), (196 - 14 * u, base - 22 * u)], (110, 215, 255), 1.2)
    # x-ray parts: engine (warning), radiator (warning), fuel tank, battery
    ex, ey = 196 + 33 * u, base - 13 * u
    eg = Image.new("L", s.img.size, 0)
    ImageDraw.Draw(eg).ellipse((s.p(ex - 34), s.p(ey - 28), s.p(ex + 34), s.p(ey + 28)), fill=200)
    eg = eg.filter(ImageFilter.GaussianBlur(s.p(12)))
    s.img.paste(Image.new("RGB", s.img.size, ORANGE), (0, 0), eg)
    s.d = ImageDraw.Draw(s.img)
    s.rect(ex - 20, ey - 12, 34, 22, 4, fill=(120, 70, 10), outline=ORANGE, width=1.6)
    for k in range(3):
        s.rect(ex - 16 + k * 10, ey - 18, 6, 7, 1.5, fill=ORANGE)
    s.rect(196 + 46 * u, base - 15 * u, 5, 26, 2, fill=(120, 70, 10), outline=ORANGE, width=1.4)
    s.rect(196 - 30 * u, base - 9 * u, 46, 14, 4, fill=(20, 60, 50), outline=GREEN, width=1.4)
    s.rect(196 + 18 * u, base - 16 * u, 14, 10, 2, fill=(20, 60, 50), outline=GREEN, width=1.4)
    # wheels
    for wx in (196 - 33 * u, 196 + 30 * u):
        s.circle(wx, base - 3, 25, fill=(10, 14, 22), outline=(110, 215, 255), width=2.2)
        s.circle(wx, base - 3, 12, outline=(70, 150, 200), width=1.4)
        for k in range(5):
            a = math.radians(k * 72 + 20)
            s.line([(wx, base - 3), (wx + 12 * math.cos(a), base - 3 + 12 * math.sin(a))], (70, 150, 200), 1.2)
    # marker
    mx, my = ex - 2, ey - 70
    s.line([(mx, my + 16), (mx, ey - 22)], ORANGE, 1.6)
    s.circle(mx, my, 15, fill=ORANGE)
    s.text(mx, my - 10, "!", 19, "Bold", BLACK, anchor="ma")
    s.rect(mx - 152, my - 14, 128, 28, 14, fill=(40, 30, 10), outline=ORANGE, width=1.2)
    s.text(mx - 88, my - 7, "Cooling · P0128", 12, "SemiBold", ORANGE, anchor="ma")
    # controls
    for i, t in enumerate(["X-ray", "Spin", "Reset"]):
        x = 16 + i * 84
        s.rect(x, 432, 76, 28, 14, fill=(30, 40, 58))
        s.text(x + 38, 438, t, 13, "SemiBold", BLUE, anchor="ma")
    lx = 196
    for t, c in [("OK", GREEN), ("Warning", ORANGE), ("Urgent", RED)]:
        s.circle(lx, 150, 4, fill=c)
        s.text(lx + 7, 143, t, 11, "Medium", TXT2)
        lx += s.tw(t, 11, "Medium") + 18
    # parts list
    y = 486
    s.text(32, y, "PARTS", 13, "Regular", TXT2)
    y += 22
    parts = [("Cooling system", "Warning · P0128", ORANGE), ("Fuel and air", "Watch · P0171 pending", ORANGE),
             ("Engine", "OK · 2,150 rpm", GREEN), ("Battery and charging", "OK · 14.2 V", GREEN),
             ("Transmission", "OK", GREEN)]
    s.rect(16, y, 361, 52 * len(parts), 12, fill=CARD)
    for i, (n, st, c) in enumerate(parts):
        yy = y + i * 52
        if i:
            s.rect(48, yy, 329, 0.5, fill=SEP)
        s.circle(32, yy + 26, 6, fill=c)
        s.text(48, yy + 16, n, 16)
        s.text(345, yy + 17, st, 14, "Regular", TXT2, anchor="ra")
        s.line([(357, yy + 21), (362, yy + 26), (357, yy + 31)], TXT3, 2)
    tab_bar(s, 1)
    return s.img


def screen_paused():
    s = Screen()
    live_header(s, "12.6 V", "Resting", "61%", "≈ 45 L", 0.61, "48,215 km", "Service in 1,785 km", 0.82,
                GREEN, "Engine off, paused", INDIGO)
    y = 248
    s.rect(16, y, 361, 214, 16, fill=(30, 30, 52))
    s.circle(36, y + 26, 10, fill=INDIGO)
    s.circle(41, y + 22, 8, fill=(30, 30, 52))
    s.text(46, y + 30, "z", 10, "Bold", INDIGO)
    s.para(56, y + 14, "Engine off, so the app has stopped asking the car for data", 16, 305, "SemiBold")
    s.para(32, y + 66, "This lets the car's computers sleep and saves its battery. The reader's battery voltage "
           "is checked every 30 seconds, and reading starts again by itself when the engine starts.",
           14, 330, "Regular", (200, 200, 215))
    for i, t in enumerate(["Check now", "Read anyway (5 min)"]):
        x = 32 + i * 116
        w = s.tw(t, 14, "SemiBold") + 28
        s.rect(x, y + 166, w, 32, 16, fill=(44, 44, 80))
        s.text(x + w / 2, y + 173, t, 14, "SemiBold", (160, 160, 255), anchor="ma")
    y += 228
    s.rect(16, y, 361, 150, 16, fill=(20, 40, 30))
    sx, sy = 40, y + 26                         # shield
    s.d.polygon([(s.p(x), s.p(yv)) for x, yv in [(sx, sy - 6), (sx + 22, sy), (sx + 22, sy + 18),
                                                   (sx + 11, sy + 32), (sx, sy + 18)]], fill=GREEN)
    s.line([(sx + 6, sy + 12), (sx + 10, sy + 17), (sx + 17, sy + 7)], (20, 40, 30), 2.6)
    s.text(76, y + 18, "Read-only by design", 17, "SemiBold")
    s.para(76, y + 46, "Carlume only reads. Clearing codes and every write command are blocked in its code, "
           "so it can't change anything in your car.", 14, 285, "Regular", (200, 220, 205))
    y += 164
    card(s, 16, y, 361, 136)
    s.text(32, y + 14, "Battery", 15, "SemiBold", TXT2)
    s.rect(32, y + 50, 120, 60, 10, outline=(110, 110, 116), width=2)
    s.rect(38, y + 56, 84, 48, 6, fill=GREEN)
    s.rect(153, y + 70, 7, 20, 2, fill=(110, 110, 116))
    s.text(184, y + 46, "12.6", 40, "Bold", display=True)
    s.text(184 + s.tw("12.6", 40, "Bold") + 4, y + 56, "V", 17, "SemiBold", TXT2)
    s.text(184, y + 98, "Resting, healthy", 15, "SemiBold", GREEN)
    s.text(184, y + 120, "Warns you below 12.0 V", 12, "Regular", TXT2)
    tab_bar(s, 0)
    return s.img


def screen_logs():
    s = Screen()
    status_bar(s)
    s.line([(22, 62), (14, 71), (22, 80)], BLUE, 3)
    s.text(30, 61, "Settings", 17, "Regular", BLUE)
    # share icon
    s.rect(357, 64, 18, 18, 3, outline=BLUE, width=2)
    s.rect(362, 62, 8, 4, fill=BLACK)
    s.line([(366, 56), (366, 72)], BLUE, 2)
    s.line([(361, 61), (366, 56), (371, 61)], BLUE, 2)
    s.text(16, 104, "Logs", 34, "Bold", display=True)
    y = 160
    s.text(32, y, "DAILY VALUES", 13, "Regular", TXT2)
    y += 22
    days = [("Sun 20 Dec 2026", "4.2 MB"), ("Sat 19 Dec 2026", "3.1 MB"), ("Fri 18 Dec 2026", "2.7 MB"),
            ("Thu 17 Dec 2026", "2.9 MB"), ("Wed 16 Dec 2026", "1.6 MB")]
    s.rect(16, y, 361, 64 * len(days), 12, fill=CARD)
    for i, (dname, size) in enumerate(days):
        yy = y + i * 64
        off = -84 if i == 1 else 0
        if i == 1:
            s.rect(293, yy, 84, 64, 0, fill=BLUE)
            s.rect(330, yy + 12, 12, 12, 2, outline=TXT, width=1.6)
            s.line([(336, yy + 6), (336, yy + 18)], TXT, 1.6)
            s.text(335, yy + 34, "Share", 13, "SemiBold", TXT, anchor="ma")
            s.rect(16, yy, 277, 64, 0, fill=CARD)
        if i and i != 2:
            s.rect(56 + off, yy, 321, 0.5, fill=SEP)
        elif i == 2:
            s.rect(56, yy, 321, 0.5, fill=SEP)
        bx = 32 + off
        s.rect(bx, yy + 14, 18, 16, 2, outline=BLUE, width=1.5)
        s.rect(bx, yy + 19, 18, 1.2, fill=BLUE)
        s.rect(bx + 6, yy + 14, 1.2, 16, fill=BLUE)
        s.text(bx + 30, yy + 11, dname, 17)
        s.text(bx + 30, yy + 36, f"Every value, once a second · {size}", 12, "Regular", TXT2)
        if i != 1:
            s.line([(357, yy + 27), (362, yy + 32), (357, yy + 37)], TXT3, 2)
    y += 64 * len(days) + 10
    s.para(32, y, "Swipe left to share one file, or tap to look inside.", 13, 330, "Regular", TXT2)
    y += 40
    s.text(32, y, "EVENTS", 13, "Regular", TXT2)
    y += 22
    s.rect(16, y, 361, 64, 12, fill=CARD)
    for k in range(3):
        s.rect(32, y + 16 + k * 6, 18, 2, fill=BLUE)
    s.text(62, y + 11, "Events", 17)
    s.text(62, y + 36, "Connects, alerts, pauses · 18 KB", 12, "Regular", TXT2)
    s.line([(357, y + 27), (362, y + 32), (357, y + 37)], TXT3, 2)
    y += 84
    s.rect(16, y, 361, 48, 12, fill=CARD)
    s.rect(32, y + 16, 18, 14, 2, outline=BLUE, width=1.6)
    s.rect(30, y + 13, 22, 5, 1.5, fill=BLUE)
    s.text(62, y + 14, "Share all logs (zip)", 17, "Regular", BLUE)
    y += 58
    s.para(32, y, "Choose Save to Files to download, or send by WhatsApp, Mail or AirDrop. "
           "The files open in Excel, Numbers or Google Sheets.", 13, 330, "Regular", TXT2)
    tab_bar(s, 4)
    return s.img


SLIDES = [
    ("01-live", "Your car's health, live", "Battery, fuel, odometer and service at a glance", screen_live),
    ("02-codes", "Check engine light, explained", "Every fault code in plain words, with what to do next", screen_codes),
    ("03-alerts", "Alerts the moment something's wrong", "Overheating, new fault codes and battery warnings", None),
    ("04-3d", "See the problem in 3D", "Your car lights up the part that needs attention", screen_3d),
    ("05-readonly", "Only reads. Never changes.", "It also pauses when the engine is off", screen_paused),
    ("06-logs", "Every drive, saved", "Open, save or share your logs as spreadsheet files", screen_logs),
]


def main():
    icon = Image.open(ICON).convert("RGB")
    os.makedirs(OUT_DIR, exist_ok=True)
    for name, title, sub, fn in SLIDES:
        img = background()
        headline(img, title, sub)
        screen = screen_lock(icon) if fn is None else fn()
        place_phone(img, screen)
        img = img.resize((OUT_W, OUT_H), Image.LANCZOS)
        img.save(os.path.join(OUT_DIR, f"Carlume-6.9in-{name}.png"), optimize=True)
        print("saved", name)


if __name__ == "__main__":
    main()
