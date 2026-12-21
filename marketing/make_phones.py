"""Phone pictures for the Carlume sales deck, drawn with the App Store screenshot helpers."""
import sys, math
sys.argv = ["x", "/home/user/Carlume-iOS/AppStore/Carlume-AppStore-icon-1024.png", "/tmp/unused"]
sys.path.insert(0, "/home/user/Carlume-iOS/AppStore/source")
import make_shots as M
from make_shots import Screen, status_bar, large_title, TXT, TXT2, TXT3, CARD, CARD2, SEP, BLUE, GREEN, ORANGE, RED, INDIGO, TEAL
from PIL import Image, ImageDraw, ImageFilter
import numpy as np

SS = M.SS
PINK = (255, 55, 95)
PURPLE = (191, 90, 242)


def gradient_box(s, x, y, w, h, r, c1, c2):
    px, py, pw, ph = int(s.p(x)), int(s.p(y)), int(s.p(w)), int(s.p(h))
    t = np.linspace(0, 1, pw)[None, :, None] * 0.6 + np.linspace(0, 1, ph)[:, None, None] * 0.4
    arr = np.array(c1, float) * (1 - t) + np.array(c2, float) * t
    tile = Image.fromarray(arr.astype(np.uint8), "RGB")
    mask = Image.new("L", (pw, ph), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, pw - 1, ph - 1), int(s.p(r)), fill=255)
    s.img.paste(tile, (px, py), mask)


def check(s, cx, cy, size, color, width=2.6):
    s.line([(cx - size * 0.45, cy), (cx - size * 0.1, cy + size * 0.35), (cx + size * 0.5, cy - size * 0.35)], color, width)


def icon_square(s, x, y, color, glyph, size=40):
    s.rect(x, y, size, size, 11, fill=tuple(int(c * 0.22) for c in color))
    cx, cy = x + size / 2, y + size / 2
    if glyph == "tyre":
        s.circle(cx, cy, 11, outline=color, width=3); s.circle(cx, cy, 4.5, fill=color)
    elif glyph == "light":
        s.circle(cx - 3, cy, 6, fill=color)
        for k in (-6, 0, 6): s.line([(cx + 5, cy + k), (cx + 12, cy + k * 1.3)], color, 2)
    elif glyph == "car":
        s.rect(cx - 12, cy - 1, 24, 8, 3, fill=color); s.rect(cx - 7, cy - 7, 14, 7, 3, fill=color)
        s.circle(cx - 7, cy + 8, 3, fill=color); s.circle(cx + 7, cy + 8, 3, fill=color)
    else:
        s.line([(cx - 10, cy + 7), (cx - 6, cy - 7), (cx + 6, cy - 7), (cx + 10, cy + 7), (cx - 10, cy + 7)], color, 2.4)


def pill(s, x, y, w, label, color, on):
    if on:
        s.rect(x, y, w, 30, 15, fill=color)
        s.text(x + w / 2, y + 15, label, 12.5, "SemiBold", TXT, anchor="mm")
    else:
        s.rect(x, y, w, 30, 15, fill=tuple(int(c * 0.2) for c in color))
        s.text(x + w / 2, y + 15, label, 12.5, "SemiBold", color, anchor="mm")


def nav_title(s, t, left="Cancel", right=None):
    s.text(196.5, 64, t, 17, "SemiBold", anchor="ma")
    if left: s.text(16, 64, left, 17, "Regular", BLUE)
    if right: s.text(377, 64, right, 17, "SemiBold", BLUE, anchor="ra")


# --------------------------------------------------------------------------- check-in
def screen_checkin():
    s = Screen()
    status_bar(s, "7:42")
    nav_title(s, "Check-in", "Cancel", "Rest OK")
    gradient_box(s, 16, 100, 361, 112, 22, (255, 149, 0), PINK)
    s.arc(62, 156, 27, 0, 360, (255, 205, 170), 6)
    s.arc(62, 156, 27, 270, 270 + 360 * 6 / 13, TXT, 6)
    s.circle(62, 156, 7, fill=TXT)
    for k in range(8):
        a = math.radians(k * 45)
        s.line([(62 + 10 * math.cos(a), 156 + 10 * math.sin(a)), (62 + 14 * math.cos(a), 156 + 14 * math.sin(a))], TXT, 2)
    s.text(104, 122, "Start of day check", 20, "Bold", TXT)
    s.text(104, 150, "Van 3 · Toyota Hiace", 13, "Medium", TXT)
    s.text(104, 172, "Monday 21 Dec · 6 of 13 done", 11.5, "Regular", (255, 235, 225))
    s.text(16, 232, "From the car", 19, "Bold")
    for i, (v, c, col) in enumerate([("48,215", "Odometer", BLUE), ("62%", "Fuel", ORANGE), ("12.6 V", "Battery", GREEN), ("None", "Codes", TEAL)]):
        x = 16 + i * 92
        s.rect(x, 264, 85, 70, 14, fill=CARD)
        s.circle(x + 42.5, 284, 7, fill=col)
        s.text(x + 42.5, 300, v, 14, "Bold", anchor="ma")
        s.text(x + 42.5, 318, c, 10, "Regular", TXT2, anchor="ma")
    s.text(16, 356, "Outside", 19, "Bold")
    rows = [("Tyres", "No flat or low tyre, no cuts", "tyre", "ok"),
            ("Lights and indicators", "Headlights, brake lights work", "light", "ok"),
            ("Body and mirrors", "No new dents or scratches", "car", "issue"),
            ("Windscreen and wipers", "No cracks, wipers clean", "glass", None)]
    y = 390
    for label, hint, glyph, res in rows:
        h = 150 if res == "issue" else 112
        col = GREEN if res == "ok" else ORANGE if res == "issue" else BLUE
        s.rect(16, y, 361, h, 18, fill=CARD)
        if res: s.rect(16, y, 361, h, 18, outline=tuple(int(c * 0.6) for c in col), width=1.5)
        icon_square(s, 30, y + 14, col, glyph)
        s.text(82, y + 15, label, 15.5, "SemiBold")
        s.text(82, y + 36, hint, 11.5, "Regular", TXT2)
        if res == "ok":
            s.circle(353, y + 32, 11, fill=GREEN); check(s, 353, y + 32, 11, TXT, 2.2)
        if res == "issue":
            s.circle(353, y + 32, 11, fill=ORANGE); s.text(353, y + 33, "!", 14, "Bold", TXT, anchor="mm")
        for k, (lab, c, key) in enumerate([("OK", GREEN, "ok"), ("Problem", ORANGE, "issue"), ("N/A", (142, 142, 147), "na")]):
            pill(s, 30 + k * 114, y + 66, 106, lab, c, res == key)
        if res == "issue":
            s.rect(30, y + 106, 333, 32, 10, fill=(60, 40, 15))
            s.text(42, y + 114, "Scratch on rear left door", 12.5, "Regular", (255, 200, 140))
        y += h + 12
    s.rect(0, s.h_pt - 96, 393, 96, fill=(18, 18, 20))
    s.rect(16, s.h_pt - 84, 361, 52, 16, fill=(99, 99, 102))
    s.text(196.5, s.h_pt - 58, "7 left to check", 16, "SemiBold", TXT, anchor="mm")
    return s.img


# --------------------------------------------------------------------------- accident report
def screen_incident():
    s = Screen((0, 0, 0))
    status_bar(s, "16:05")
    nav_title(s, "Report an accident", "Cancel", "Send")
    s.rect(16, 100, 174, 92, 16, fill=(60, 40, 12))
    s.circle(103, 128, 13, outline=ORANGE, width=3); s.circle(103, 128, 4, fill=ORANGE)
    s.text(103, 152, "Issue", 15, "SemiBold", ORANGE, anchor="ma")
    gradient_box(s, 203, 100, 174, 92, 16, (255, 80, 70), (200, 30, 50))
    s.line([(290, 114), (304, 140), (276, 140), (290, 114)], TXT, 3)
    s.rect(288.8, 122, 2.4, 9, 1, fill=TXT); s.circle(290, 135, 1.6, fill=TXT)
    s.text(290, 152, "Accident", 15, "SemiBold", TXT, anchor="ma")
    s.rect(16, 206, 361, 36, 12, fill=(50, 15, 15))
    s.text(30, 216, "If anyone is hurt, call 999 first.", 12.5, "Medium", RED)
    s.text(30, 258, "WHAT HAPPENED", 11.5, "Regular", TXT2)
    s.rect(16, 278, 361, 214, 12, fill=CARD)
    s.text(30, 292, "Rear bumper hit at a signal", 15)
    s.rect(30, 322, 333, 0.6, fill=SEP)
    s.para(30, 332, "Car behind braked late at the Al Wasl signal. Rear bumper and tail light damaged.", 14, 330, "Regular", TXT2)
    s.rect(30, 382, 333, 0.6, fill=SEP)
    s.rect(30, 394, 333, 30, 8, fill=CARD2)
    for k, lab in enumerate(["Low", "Medium", "High"]):
        if k == 2: s.rect(30 + k * 111 + 2, 396, 107, 26, 7, fill=(99, 99, 102))
        s.text(30 + k * 111 + 55, 409, lab, 13, "Medium", TXT, anchor="mm")
    s.rect(30, 436, 333, 0.6, fill=SEP)
    s.text(30, 450, "When", 15); s.text(363, 450, "21 Dec, 15:48", 15, "Regular", BLUE, anchor="ra")
    s.text(30, 508, "ACCIDENT DETAILS", 11.5, "Regular", TXT2)
    s.rect(16, 528, 361, 140, 12, fill=CARD)
    s.text(30, 542, "Someone was injured", 15)
    s.rect(316, 539, 48, 28, 14, fill=(60, 60, 64)); s.circle(331, 553, 12, fill=TXT)
    s.rect(30, 578, 333, 0.6, fill=SEP)
    s.text(30, 590, "Other vehicle: Dubai L 48213, Nissan", 14, "Regular", TXT)
    s.rect(30, 620, 333, 0.6, fill=SEP)
    s.text(30, 632, "Police report: DXB-2612-0841", 14, "Regular", TXT)
    s.text(30, 688, "PHOTOS", 11.5, "Regular", TXT2)
    s.rect(16, 708, 361, 130, 12, fill=CARD)
    s.text(30, 722, "Change photos (4)", 15, "Regular", BLUE)
    for k, col in enumerate([(120, 128, 140), (90, 100, 115), (140, 120, 100), (100, 110, 95)]):
        x = 30 + k * 80
        gradient_box(s, x, 754, 70, 70, 10, col, tuple(int(c * 0.6) for c in col))
    return s.img


# --------------------------------------------------------------------------- documents
def screen_docs():
    s = Screen()
    status_bar(s, "9:00")
    nav_title(s, "Documents", None, "Done")
    s.rect(16, 100, 361, 32, 9, fill=CARD2)
    s.rect(18, 102, 178, 28, 7, fill=(99, 99, 102))
    s.text(107, 116, "Documents", 13, "SemiBold", TXT, anchor="mm")
    s.text(286, 116, "My reports", 13, "Medium", TXT, anchor="mm")

    def section(y, title, items):
        s.text(30, y, title.upper(), 12, "Regular", TXT2)
        s.circle(360, y + 7, 11, fill=BLUE); s.text(360, y + 7.5, "+", 17, "Bold", TXT, anchor="mm")
        y += 26
        s.rect(16, y, 361, 64 * len(items), 12, fill=CARD)
        for i, (name, sub, col, glyph, tint) in enumerate(items):
            yy = y + i * 64
            s.rect(30, yy + 14, 36, 36, 10, fill=tint)
            s.text(48, yy + 32, glyph, 16, "Bold", TXT, anchor="mm")
            s.text(80, yy + 15, name, 15, "SemiBold")
            s.text(80, yy + 36, sub, 12, "Regular", col if col != GREEN else TXT2)
            s.circle(355, yy + 32, 5, fill=col)
            if i < len(items) - 1: s.rect(80, yy + 63.5, 297, 0.6, fill=SEP)
        return y + 64 * len(items) + 26

    y = section(152, "My documents", [
        ("Driving licence", "Valid until 12 Aug 2028", GREEN, "ID", BLUE),
        ("National ID", "Expires in 21 days", ORANGE, "ID", BLUE),
        ("Visa / residence", "Expired 3 days ago", RED, "V", BLUE),
    ])
    y = section(y, "Van 3", [
        ("Vehicle registration", "Valid until 2 May 2027", GREEN, "R", TEAL),
        ("Insurance", "Expires in 9 days", ORANGE, "I", INDIGO),
        ("Inspection / test", "Valid until 2 May 2027", GREEN, "T", TEAL),
    ])
    s.rect(16, y, 361, 92, 14, fill=(52, 36, 10))
    s.text(30, y + 14, "Reminder · 9:00", 12, "SemiBold", ORANGE)
    s.para(30, y + 36, "Insurance for Van 3 expires on 30 Dec. Time to renew.", 14, 330, "Regular", TXT)
    return s.img


# --------------------------------------------------------------------------- manager board
def screen_fleet():
    s = Screen()
    status_bar(s, "10:30")
    large_title(s, "Vehicles", 58)
    s.rect(16, 116, 361, 74, 12, fill=CARD)
    for k, (v, lab, col) in enumerate([("12", "Vehicles", TXT), ("1", "Urgent", RED), ("2", "Warnings", ORANGE), ("9", "Driving", GREEN)]):
        cx = 61 + k * 90
        s.text(cx, 132, v, 24, "Bold", col, anchor="ma")
        s.text(cx, 164, lab, 11, "Regular", TXT2, anchor="ma")
    rows = [("Van 3", "D 48213", "Ahmed · 12.4 V · 62% fuel", RED, "P0128 · Checked in 7:42", "Driving"),
            ("Van 1", "D 21907", "Ravi · 14.1 V · 80% fuel", GREEN, "Checked in 7:15", "Driving"),
            ("Truck 2", "S 99012", "Joseph · 13.9 V · 45% fuel", ORANGE, "Checked in 6:58 · 1 problem", "Driving"),
            ("Van 4", "D 55120", "Sara · 12.6 V · 30% fuel", GREEN, "Checked out 18:05", ""),
            ("Pickup 1", "A 30071", "Omar · 14.0 V · 71% fuel", GREEN, "Checked in 8:01", "Driving"),
            ("Van 5", "D 61844", "No driver yet", (142, 142, 147), "", "")]
    y = 206
    s.rect(16, y, 361, 92 * len(rows), 12, fill=CARD)
    for i, (n, plate, line, col, sub, drv) in enumerate(rows):
        yy = y + i * 92
        s.circle(36, yy + 46, 6, fill=col)
        s.text(54, yy + 14, n, 16, "SemiBold")
        s.text(54 + s.tw(n, 16, "SemiBold") + 8, yy + 17, plate, 12, "Regular", TXT2)
        s.text(54, yy + 40, line, 12.5, "Regular", TXT2)
        if sub: s.text(54, yy + 62, sub, 11.5, "SemiBold", RED if sub.startswith("P0") else (ORANGE if "problem" in sub else GREEN))
        if drv: s.text(363, yy + 16, drv, 11, "Bold", GREEN, anchor="ra")
        if i < len(rows) - 1: s.rect(54, yy + 91.5, 323, 0.6, fill=SEP)
    y = s.h_pt - 84
    s.rect(0, y, 393, 84, fill=(18, 18, 20))
    for k, n in enumerate(["Vehicles", "Alerts", "Incidents", "Documents", "Manage"]):
        cx = 39 + k * 78.75
        c = BLUE if k == 0 else TXT3
        s.rect(cx - 10, y + 16, 20, 18, 5, outline=c, width=2)
        s.text(cx, y + 42, n, 10, "Medium", c, anchor="ma")
    s.rect(130, s.h_pt - 9, 134, 5, 2.5, fill=TXT)
    return s.img


def phone_png(screen, out, width=560):
    pw, ph = M.PHONE_W * SS, M.PHONE_H * SS
    img = Image.new("RGBA", (pw + 80 * SS, ph + 120 * SS), (0, 0, 0, 0))
    x0, y0 = 40 * SS, 30 * SS
    sh = Image.new("L", img.size, 0)
    ImageDraw.Draw(sh).rounded_rectangle((x0, y0 + 30 * SS, x0 + pw, y0 + ph + 30 * SS), 150 * SS, fill=150)
    sh = sh.filter(ImageFilter.GaussianBlur(30 * SS))
    shadow = Image.new("RGBA", img.size, (0, 0, 0, 255)); shadow.putalpha(sh)
    img = Image.alpha_composite(img, shadow)
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((x0, y0, x0 + pw, y0 + ph), 150 * SS, fill=(38, 46, 62, 255))
    d.rounded_rectangle((x0 + 4 * SS, y0 + 4 * SS, x0 + pw - 4 * SS, y0 + ph - 4 * SS), 146 * SS, fill=(14, 16, 22, 255))
    sx, sy = x0 + M.BEZEL * SS, y0 + M.BEZEL * SS
    mask = Image.new("L", screen.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, screen.size[0] - 1, screen.size[1] - 1), 128 * SS, fill=255)
    img.paste(screen.convert("RGBA"), (sx, sy), mask)
    iw, ih = 250 * SS, 74 * SS
    cx = x0 + pw // 2
    d.rounded_rectangle((cx - iw // 2, sy + 28 * SS, cx + iw // 2, sy + 28 * SS + ih), ih // 2, fill=(0, 0, 0, 255))
    h = int(img.size[1] * width / img.size[0])
    img.resize((width, h), Image.LANCZOS).save(out)
    print("saved", out)


if __name__ == "__main__":
    phone_png(M.screen_live(), "phone-live.png")
    phone_png(M.screen_codes(), "phone-codes.png")
    phone_png(screen_checkin(), "phone-checkin.png")
    phone_png(screen_incident(), "phone-incident.png")
    phone_png(screen_docs(), "phone-docs.png")
    phone_png(screen_fleet(), "phone-fleet.png")
