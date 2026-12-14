"""Meetsmith promo: brand motion graphics with mock UI, no screenshots needed.
python3 promo2.py <app_icon_png> <out_dir>"""
import sys, os, math, subprocess, random
from functools import lru_cache
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ICON, OUT = sys.argv[1], sys.argv[2]
os.makedirs(OUT, exist_ok=True)
W, H, FPS = 1920, 1080, 30
CHAR = (20, 23, 28); CREAM = (233, 228, 218); ORANGE = (242, 106, 46); WARM = (247, 245, 240)
MUTED = (112, 109, 104); LINE = (222, 217, 208); WHITE = (255, 255, 255); GRAYTXT = (170, 166, 158)
F = "/usr/share/fonts/opentype/inter/"
HEB = "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf"
HEBB = "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf"

@lru_cache(None)
def font(name, size):
    path = name if name.startswith("/") else F + name
    return ImageFont.truetype(path, size)

def clamp(x, a=0.0, b=1.0): return max(a, min(b, x))
def ease(x): x = clamp(x); return 1 - (1 - x) ** 3
def ease_io(x): x = clamp(x); return 3 * x * x - 2 * x * x * x
def back(x):
    x = clamp(x); c1 = 1.70158; c3 = c1 + 1
    return 1 + c3 * (x - 1) ** 3 + c1 * (x - 1) ** 2
def prog(t, a, b): return clamp((t - a) / (b - a)) if b > a else float(t >= a)
def typed(text, t, a, cps=28):
    n = int(max(0, t - a) * cps); return text[:n]

# ---------- background ----------
def make_bg():
    bg = Image.new("RGBA", (W, H), WARM + (255,))
    d = ImageDraw.Draw(bg)
    for x in range(0, W, 36):
        for y in range(0, H, 36):
            d.ellipse((x - 1.4, y - 1.4, x + 1.4, y + 1.4), fill=(225, 220, 211, 255))
    return bg
BG = make_bg()

@lru_cache(None)
def glow(r, alpha):
    g = Image.new("RGBA", (r * 4, r * 4), (0, 0, 0, 0))
    ImageDraw.Draw(g).ellipse((r, r, r * 3, r * 3), fill=ORANGE + (alpha,))
    return g.filter(ImageFilter.GaussianBlur(r * 0.55))

STATIC = bool(os.environ.get('PROMO_STATIC'))
def background(T):
    im = BG.copy()
    if STATIC: T = 0.0
    gx = int(1280 + 120 * math.sin(T * 0.35)); gy = int(540 + 80 * math.cos(T * 0.28))
    g = glow(330, 95)
    im.alpha_composite(g, (gx - g.width // 2, gy - g.height // 2))
    return im

@lru_cache(None)
def shadow(w, h, r, blur=34, alpha=95, dy=22):
    pad = blur * 3
    s = Image.new("RGBA", (w + pad * 2, h + pad * 2), (0, 0, 0, 0))
    ImageDraw.Draw(s).rounded_rectangle((pad, pad + dy, pad + w, pad + h + dy), radius=r, fill=CHAR + (alpha,))
    return s.filter(ImageFilter.GaussianBlur(blur)), pad

def card(w, h, fill, r=30, shadow_on=True):
    """Return an RGBA layer (with shadow) and the offset of the card inside it."""
    if shadow_on:
        s, pad = shadow(w, h, r)
        layer = s.copy()
    else:
        pad = 0; layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(layer).rounded_rectangle((pad, pad, pad + w, pad + h), radius=r, fill=fill)
    return layer, pad

def place(frame, layer, x, y, alpha=1.0, scale=1.0):
    if scale != 1.0:
        layer = layer.resize((max(1, int(layer.width * scale)), max(1, int(layer.height * scale))), Image.BICUBIC)
    if alpha < 1.0:
        a = layer.getchannel("A").point(lambda v: int(v * clamp(alpha)))
        layer = layer.copy(); layer.putalpha(a)
    frame.alpha_composite(layer, (int(x), int(y)))

def fade_layer(layer, alpha):
    if alpha >= 1: return layer
    layer = layer.copy(); layer.putalpha(layer.getchannel("A").point(lambda v: int(v * clamp(alpha)))); return layer

ICON_IMG = Image.open(ICON).convert("RGBA")
@lru_cache(None)
def icon(size): return ICON_IMG.resize((size, size), Image.LANCZOS)

def wordmark(d, x, y, size, color=CHAR, anchor_center=False):
    f1, f2 = font("InterDisplay-Regular.otf", size), font("InterDisplay-Bold.otf", size)
    w1 = d.textlength("Meet", font=f1); w2 = d.textlength("smith", font=f2)
    if anchor_center: x -= (w1 + w2) / 2
    d.text((x, y), "Meet", font=f1, fill=color); d.text((x + w1, y), "smith", font=f2, fill=color)
    return w1 + w2

def caption(frame, t, kicker, lines, x=150, y=330):
    """Left-side text block: orange kicker, big headline, slides up and fades in."""
    layer = Image.new("RGBA", (900, 520), (0, 0, 0, 0)); d = ImageDraw.Draw(layer)
    d.text((0, 0), kicker, font=font("Inter-Bold.otf", 24), fill=ORANGE)
    hy = 52
    for i, line in enumerate(lines):
        d.text((0, hy), line, font=font("InterDisplay-Black.otf", 76), fill=CHAR); hy += 88
    a = ease(prog(t, 0.0, 0.55))
    place(frame, layer, x, y + (1 - a) * 40, alpha=a)

def mac_dots(d, x, y):
    for i, c in enumerate(((255, 95, 87), (254, 188, 46), (40, 200, 64))):
        d.ellipse((x + i * 24, y, x + 14 + i * 24, y + 14), fill=c)

def cursor(frame, x, y, pressed=False):
    s = 0.88 if pressed else 1.0
    pts = [(0, 0), (0, 34), (9, 26), (16, 41), (22, 38), (15, 24), (27, 24)]
    pts = [(x + px * s, y + py * s) for px, py in pts]
    d = ImageDraw.Draw(frame)
    d.polygon([(px + 2, py + 3) for px, py in pts], fill=(0, 0, 0, 70))
    d.polygon(pts, fill=WHITE, outline=CHAR, width=2)

# ---------- scenes ----------
def scene_intro(t):
    f = background(t + 0.0); d = ImageDraw.Draw(f)
    p = back(prog(t, 0.1, 0.8)); size = int(220 * max(0.01, p))
    if size > 2:
        ic = icon(size); f.alpha_composite(ic, (W // 2 - size // 2, 290 + (220 - size) // 2))
    a = ease(prog(t, 0.6, 1.2))
    layer = Image.new("RGBA", (W, 260), (0, 0, 0, 0)); ld = ImageDraw.Draw(layer)
    wordmark(ld, W // 2, 0, 110, anchor_center=True)
    place(f, layer, 0, 540 + (1 - a) * 30, alpha=a)
    b = ease(prog(t, 1.2, 1.8))
    layer = Image.new("RGBA", (W, 80), (0, 0, 0, 0)); ld = ImageDraw.Draw(layer)
    parts = [("Your meetings.  ", CHAR), ("Your Mac.  ", CHAR), ("Your AI.", ORANGE)]
    fnt = font("InterDisplay-SemiBold.otf", 46)
    total = sum(ld.textlength(s, font=fnt) for s, _ in parts); x = (W - total) / 2
    for s, c in parts: ld.text((x, 0), s, font=fnt, fill=c); x += ld.textlength(s, font=fnt)
    place(f, layer, 0, 700 + (1 - b) * 20, alpha=b)
    return f

def scene_notify(t):
    f = background(t + 3); caption(f, t, "SHOWS UP ON TIME", ["It knows when", "your call starts."])
    # calendar card
    a = ease(prog(t, 0.2, 0.8))
    cw, ch = 640, 300
    layer, pad = card(cw, ch, WHITE); d = ImageDraw.Draw(layer)
    ox, oy = pad, pad
    d.text((ox + 34, oy + 28), "Today", font=font("Inter-Bold.otf", 26), fill=CHAR)
    d.text((ox + cw - 34, oy + 30), "Mon, Dec 15", font=font("Inter-Medium.otf", 22), fill=MUTED, anchor="ra")
    rows = [("1:00 PM", "Lunch", False), ("2:00 PM", "Design sync", True), ("3:30 PM", "Customer call", False)]
    ry = oy + 92
    for tm, name, hot in rows:
        if hot: d.rounded_rectangle((ox + 20, ry - 10, ox + cw - 20, ry + 50), radius=14, fill=(253, 236, 226))
        d.rounded_rectangle((ox + 34, ry, ox + 40, ry + 40), radius=3, fill=ORANGE if hot else LINE)
        d.text((ox + 58, ry + 6), tm, font=font("Inter-Medium.otf", 22), fill=MUTED)
        d.text((ox + 170, ry + 6), name, font=font("Inter-SemiBold.otf", 24), fill=CHAR)
        ry += 66
    place(f, layer, 1100 - pad, 470 - pad + (1 - a) * 40, alpha=a)
    # notification banner
    n = ease(prog(t, 0.9, 1.4))
    nw, nh = 640, 150
    layer, pad = card(nw, nh, (252, 251, 249), r=26); d = ImageDraw.Draw(layer)
    ox, oy = pad, pad
    layer.alpha_composite(icon(64), (ox + 26, oy + 26))
    d.text((ox + 108, oy + 24), "Design sync is starting", font=font("Inter-Bold.otf", 25), fill=CHAR)
    d.text((ox + 108, oy + 60), "Zoom  ·  4 people  ·  Record it?", font=font("Inter-Regular.otf", 21), fill=MUTED)
    clicked = t > 2.25
    pulse = 0.5 + 0.5 * math.sin(t * 9)
    bx = ox + 108
    btn = ORANGE if not clicked else (200, 80, 30)
    if not clicked:
        d.rounded_rectangle((bx - 4, oy + 96 - 4, bx + 124 + 4, oy + 134 + 4), radius=20, fill=ORANGE + (int(60 * pulse),))
    d.rounded_rectangle((bx, oy + 96, bx + 124, oy + 134), radius=17, fill=btn)
    d.text((bx + 62, oy + 115), "Recording" if clicked else "Record", font=font("Inter-Bold.otf", 19 if clicked else 20), fill=WHITE, anchor="mm")
    d.rounded_rectangle((bx + 138, oy + 96, bx + 262, oy + 134), radius=17, outline=LINE, width=2)
    d.text((bx + 200, oy + 115), "Not now", font=font("Inter-SemiBold.otf", 20), fill=MUTED, anchor="mm")
    place(f, layer, 1100 - pad, 260 - pad - (1 - n) * 90, alpha=n)
    # cursor travels to Record
    c = ease_io(prog(t, 1.4, 2.15))
    if t > 1.3:
        sx, sy = 1560, 900; ex, ey = 1100 + 108 + 70, 260 + 96 + 22
        cursor(f, sx + (ex - sx) * c, sy + (ey - sy) * c, pressed=2.15 < t < 2.4)
    return f

WORDS = [math.sin(i * 0.9) * 0.5 + 0.5 for i in range(60)]
def scene_record(t):
    f = background(t + 6); caption(f, t, "NO BOT IN YOUR CALL", ["Listens to your Mac.", "Transcribes on it, too."])
    a = ease(prog(t, 0.1, 0.7))
    cw, ch = 720, 600
    layer, pad = card(cw, ch, CHAR); d = ImageDraw.Draw(layer)
    ox, oy = pad, pad
    mac_dots(d, ox + 28, oy + 28)
    secs = 12 + int(t * 1.0)
    d.rounded_rectangle((ox + cw - 190, oy + 20, ox + cw - 26, oy + 56), radius=18, fill=(56, 36, 28))
    blink = (math.sin(t * 6) > -0.3)
    if blink: d.ellipse((ox + cw - 172, oy + 32, ox + cw - 160, oy + 44), fill=ORANGE)
    d.text((ox + cw - 150, oy + 26), f"REC 00:{secs:02d}", font=font("Inter-Bold.otf", 20), fill=ORANGE)
    # live waveform
    mid = oy + 150; n = 44
    for i in range(n):
        amp = abs(math.sin(i * 0.45 + t * 5.0)) * 0.6 + abs(math.sin(i * 0.17 - t * 3.1)) * 0.4
        h = 8 + 48 * amp
        col = ORANGE if 20 <= i <= 23 else (112, 110, 104)
        x = ox + 34 + i * 14.9
        d.rounded_rectangle((x, mid - h, x + 6, mid + h), radius=3, fill=col)
    # on-device chip
    d.rounded_rectangle((ox + 34, oy + 232, ox + 276, oy + 268), radius=18, fill=(40, 44, 52))
    d.text((ox + 56, oy + 238), "Transcribed on device", font=font("Inter-SemiBold.otf", 18), fill=CREAM)
    lines = [("Dana", "Can we ship the beta on Thursday?", GRAYTXT, 0.6),
             ("You", "Yes, if QA signs off by Wednesday.", ORANGE, 1.6),
             ("Omer", "I'll book the QA slot today.", (130, 190, 160), 2.5)]
    ly = oy + 300
    for who, said, col, start in lines:
        if t < start: break
        d.text((ox + 34, ly), who, font=font("Inter-Bold.otf", 23), fill=col)
        d.text((ox + 126, ly), typed(said, t, start, 34), font=font("Inter-Regular.otf", 23), fill=CREAM)
        ly += 56
    place(f, layer, 1080 - pad, 250 - pad + (1 - a) * 50, alpha=a)
    return f

def scene_summary(t):
    f = background(t + 10); caption(f, t, "YOUR AI, YOUR PLAN", ["Notes written by", "the AI you use."])
    a = ease(prog(t, 0.1, 0.7))
    cw, ch = 720, 620
    layer, pad = card(cw, ch, WHITE); d = ImageDraw.Draw(layer)
    ox, oy = pad, pad
    d.text((ox + 40, oy + 36), "Design sync", font=font("InterDisplay-Bold.otf", 36), fill=CHAR)
    d.text((ox + 40, oy + 86), "Mon, Dec 15  ·  32 min  ·  4 people", font=font("Inter-Medium.otf", 20), fill=MUTED)
    # engine chip cycles
    engines = ["Claude", "Gemini", "OpenAI"]
    idx = int(max(0, t - 0.4) / 1.05) % 3
    d.rounded_rectangle((ox + cw - 250, oy + 38, ox + cw - 36, oy + 78), radius=20, fill=(253, 236, 226))
    d.ellipse((ox + cw - 232, oy + 53, ox + cw - 222, oy + 63), fill=ORANGE)
    d.text((ox + cw - 212, oy + 46), "Written by " + engines[idx], font=font("Inter-SemiBold.otf", 19), fill=(170, 70, 25))
    d.line((ox + 40, oy + 130, ox + cw - 40, oy + 130), fill=LINE, width=2)
    y = oy + 156
    blocks = [("Decisions", ["Beta ships on Thursday.", "Pricing page waits for the beta."], 0.5, "dot"),
              ("Action items", ["Dana: QA sign-off by Wednesday", "Omer: book the QA slot today", "You: send the beta invite list"], 1.5, "box")]
    for head, items, start, kind in blocks:
        if t < start: break
        ha = ease(prog(t, start, start + 0.3))
        d.text((ox + 40, y), head, font=font("Inter-Bold.otf", 24), fill=(*CHAR, int(255 * ha)))
        y += 46
        for j, it in enumerate(items):
            st = start + 0.25 + j * 0.42
            if t < st: break
            txt = typed(it, t, st, 60)
            if kind == "dot": d.ellipse((ox + 44, y + 11, ox + 54, y + 21), fill=ORANGE)
            else:
                done = t > st + 1.1
                d.rounded_rectangle((ox + 40, y + 4, ox + 62, y + 26), radius=6, outline=ORANGE, width=2, fill=ORANGE if done else None)
                if done: d.line((ox + 45, y + 15, ox + 50, y + 21, ox + 57, y + 9), fill=WHITE, width=3)
            d.text((ox + 78, y), txt, font=font("Inter-Regular.otf", 23), fill=CHAR)
            y += 44
        y += 18
    place(f, layer, 1080 - pad, 230 - pad + (1 - a) * 50, alpha=a)
    return f

def scene_ask(t):
    f = background(t + 14); caption(f, t, "ASK ANYTHING", ["Every meeting,", "one question away."])
    a = ease(prog(t, 0.1, 0.7))
    cw, ch = 720, 580
    layer, pad = card(cw, ch, WHITE); d = ImageDraw.Draw(layer)
    ox, oy = pad, pad
    q = "When does the beta ship, and who's on QA?"
    # question bubble (right aligned once sent)
    sent = t > 1.9
    if not sent:
        d.rounded_rectangle((ox + 30, oy + ch - 100, ox + cw - 30, oy + ch - 30), radius=35, fill=(245, 243, 238), outline=LINE, width=2)
        txt = typed(q, t, 0.5, 30)
        d.text((ox + 60, oy + ch - 78), txt + ("|" if int(t * 3) % 2 == 0 else ""), font=font("Inter-Regular.otf", 23), fill=CHAR)
    else:
        bw = d.textlength(q, font=font("Inter-Medium.otf", 23)) + 50
        d.rounded_rectangle((ox + cw - 30 - bw, oy + 40, ox + cw - 30, oy + 100), radius=28, fill=CHAR)
        d.text((ox + cw - 30 - bw + 25, oy + 56), q, font=font("Inter-Medium.otf", 23), fill=CREAM)
        d.rounded_rectangle((ox + 30, oy + ch - 100, ox + cw - 30, oy + ch - 30), radius=35, fill=(245, 243, 238), outline=LINE, width=2)
        d.text((ox + 60, oy + ch - 78), "Ask about your meetings", font=font("Inter-Regular.otf", 23), fill=GRAYTXT)
        ans = ["Thursday, if QA signs off by Wednesday.", "Dana owns the sign-off, and Omer is", "booking the QA slot today."]
        y = oy + 140
        layer.alpha_composite(icon(44), (ox + 30, y))
        start = 2.2
        for i, line in enumerate(ans):
            st = start + i * 0.55
            if t < st: break
            d.text((ox + 94, y + 6 + i * 38), typed(line, t, st, 70), font=font("Inter-Regular.otf", 24), fill=CHAR)
        sa = ease(prog(t, 3.8, 4.2))
        if sa > 0:
            sx = ox + 94; sy = y + 140
            for label in ("Design sync  ·  Dec 15", "Beta review  ·  Dec 12"):
                tw = d.textlength(label, font=font("Inter-SemiBold.otf", 18)) + 34
                d.rounded_rectangle((sx, sy, sx + tw, sy + 38), radius=19, fill=(253, 236, 226, int(255 * sa)))
                d.text((sx + 17, sy + 9), label, font=font("Inter-SemiBold.otf", 18), fill=(170, 70, 25, int(255 * sa)))
                sx += tw + 12
    place(f, layer, 1080 - pad, 250 - pad + (1 - a) * 50, alpha=a)
    return f

def heb(d, xy, text, size, fill, bold=False):
    d.text(xy, text, font=font(HEBB if bold else HEB, size), fill=fill, anchor="ra", direction="rtl", language="he")

def scene_lang(t):
    f = background(t + 18); caption(f, t, "ENGLISH  &  HEBREW", ["Speaks your", "language."])
    def mini(en):
        cw, ch = 470, 400
        layer, pad = card(cw, ch, WHITE, r=26); d = ImageDraw.Draw(layer); ox, oy = pad, pad
        if en:
            d.text((ox + 32, oy + 30), "Summary", font=font("InterDisplay-Bold.otf", 30), fill=CHAR)
            d.text((ox + 32, oy + 92), "Decisions", font=font("Inter-Bold.otf", 21), fill=ORANGE)
            d.ellipse((ox + 34, oy + 139, ox + 42, oy + 147), fill=CHAR)
            d.text((ox + 56, oy + 128), "Beta ships on Thursday", font=font("Inter-Regular.otf", 21), fill=CHAR)
            d.text((ox + 32, oy + 190), "Action items", font=font("Inter-Bold.otf", 21), fill=ORANGE)
            for i, s in enumerate(["Dana: QA sign-off", "Omer: book QA slot"]):
                d.rounded_rectangle((ox + 32, oy + 230 + i * 44, ox + 50, oy + 248 + i * 44), radius=5, outline=ORANGE, width=2)
                d.text((ox + 62, oy + 226 + i * 44), s, font=font("Inter-Regular.otf", 21), fill=CHAR)
        else:
            r = ox + cw - 32
            heb(d, (r, oy + 30), "סיכום", 32, CHAR, True)
            heb(d, (r, oy + 92), "החלטות", 22, ORANGE, True)
            d.ellipse((r - 8, oy + 139, r, oy + 147), fill=CHAR)
            heb(d, (r - 22, oy + 128), "הבטא יוצאת ביום חמישי", 22, CHAR)
            heb(d, (r, oy + 190), "משימות", 22, ORANGE, True)
            for i, s in enumerate(["דנה: אישור QA", "עומר: לקבוע חלון QA"]):
                d.rounded_rectangle((r - 18, oy + 232 + i * 44, r, oy + 250 + i * 44), radius=5, outline=ORANGE, width=2)
                heb(d, (r - 30, oy + 227 + i * 44), s, 22, CHAR)
        return layer, pad
    a = ease(prog(t, 0.1, 0.6)); b = ease(prog(t, 0.6, 1.1))
    la, pad = mini(True); lb, _ = mini(False)
    place(f, la, 980 - pad, 330 - pad + (1 - a) * 50, alpha=a)
    place(f, lb, 1400 - pad, 380 - pad + (1 - b) * 50, alpha=b)
    return f

def scene_outro(t):
    f = background(t + 20); d = ImageDraw.Draw(f)
    p = back(prog(t, 0.0, 0.6)); size = int(150 * max(0.01, p))
    if size > 2: f.alpha_composite(icon(size), (W // 2 - size // 2, 150 + (150 - size) // 2))
    a = ease(prog(t, 0.3, 0.8))
    layer = Image.new("RGBA", (W, 300), (0, 0, 0, 0)); ld = ImageDraw.Draw(layer)
    wordmark(ld, W // 2, 0, 92, anchor_center=True)
    parts = [("Free for Mac.  ", CHAR), ("Windows & Linux soon.", ORANGE)]
    fnt = font("InterDisplay-SemiBold.otf", 42)
    total = sum(ld.textlength(s, font=fnt) for s, _ in parts); x = (W - total) / 2
    for s, c in parts: ld.text((x, 135), s, font=fnt, fill=c); x += ld.textlength(s, font=fnt)
    place(f, layer, 0, 330 + (1 - a) * 30, alpha=a)
    # terminal with install line typing
    b = ease(prog(t, 0.7, 1.1))
    cw, ch = 1420, 130
    layer, pad = card(cw, ch, CHAR, r=24); ld = ImageDraw.Draw(layer)
    mac_dots(ld, pad + 26, pad + 22)
    cmd = "curl -fsSL https://raw.githubusercontent.com/Meetsmith-app/meetsmith/main/install.sh | bash"
    shown = typed(cmd, t, 1.0, 75)
    ld.text((pad + 30, pad + 62), "$ ", font=font("/usr/share/fonts/truetype/liberation/LiberationMono-Bold.ttf", 22), fill=ORANGE)
    mono = font("/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf", 21)
    ld.text((pad + 62, pad + 62), shown, font=mono, fill=CREAM)
    if int(t * 3) % 2 == 0:
        cx0 = pad + 62 + ld.textlength(shown, font=mono) + 3
        ld.rectangle((cx0, pad + 62, cx0 + 11, pad + 88), fill=ORANGE)
    place(f, layer, (W - cw) // 2 - pad, 560 - pad + (1 - b) * 30, alpha=b)
    c = ease(prog(t, 2.4, 2.9))
    layer = Image.new("RGBA", (W, 120), (0, 0, 0, 0)); ld = ImageDraw.Draw(layer)
    label = "Star it on GitHub"
    fnt = font("Inter-Bold.otf", 30); tw = ld.textlength(label, font=fnt) + 110
    x0 = (W - tw) / 2
    ld.rounded_rectangle((x0, 10, x0 + tw, 82), radius=36, fill=ORANGE)
    # star glyph
    cx, cy, R, r = x0 + 50, 46, 18, 8
    pts = [(cx + (R if k % 2 == 0 else r) * math.sin(k * math.pi / 5), cy - (R if k % 2 == 0 else r) * math.cos(k * math.pi / 5)) for k in range(10)]
    ld.polygon(pts, fill=WHITE)
    ld.text((x0 + 80, 26), label, font=fnt, fill=WHITE)
    ld.text((W / 2, 100), "github.com/Meetsmith-app/meetsmith", font=font("Inter-Medium.otf", 24), fill=MUTED, anchor="mt")
    place(f, layer, 0, 770 + (1 - c) * 25, alpha=c)
    return f

SCENES = [(scene_intro, 2.6), (scene_notify, 3.2), (scene_record, 4.0), (scene_summary, 4.0),
          (scene_ask, 4.6), (scene_lang, 2.8), (scene_outro, 4.4)]
X = 0.4
starts = []; acc = 0.0
for fn, dur in SCENES: starts.append(acc); acc += dur
TOTAL = acc

def frame_at(T):
    for i, (fn, dur) in enumerate(SCENES):
        s = starts[i]
        if s <= T < s + dur or i == len(SCENES) - 1:
            img = fn(T - s)
            if i + 1 < len(SCENES) and T > s + dur - X:
                k = ease_io((T - (s + dur - X)) / X)
                nxt = SCENES[i + 1][0](T - starts[i + 1])
                img = Image.blend(img, nxt, k)
            return img

def main():
    only = os.environ.get("PROMO_STILLS")
    if only:
        for T in [float(v) for v in only.split(",")]:
            frame_at(T).convert("RGB").save(os.path.join(OUT, f"still-{T:05.2f}.png"))
        return
    mp4 = os.path.join(OUT, "meetsmith-promo.mp4")
    p = subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
                          "-c:v", "libx264", "-preset", "slow", "-crf", "18", "-pix_fmt", "yuv420p", "-movflags", "+faststart", mp4], stdin=subprocess.PIPE)
    n = int(TOTAL * FPS)
    for k in range(n):
        p.stdin.write(frame_at(k / FPS).convert("RGB").tobytes())
    p.stdin.close(); p.wait()
    frame_at(starts[3] + 3.5).convert("RGB").save(os.path.join(OUT, "meetsmith-promo-poster.png"))
    gif = os.path.join(OUT, "meetsmith-promo.gif")
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", mp4, "-vf",
                    "fps=12,scale=960:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=96:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle", gif], check=True)
    print(mp4, gif, round(TOTAL, 1))

main()
