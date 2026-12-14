import sys, math, random
from PIL import Image, ImageDraw, ImageFont, ImageFilter
S = 2
W, H = 1280 * S, int(sys.argv[3]) * S if len(sys.argv) > 3 else 600 * S
CHAR=(20,23,28); CREAM=(233,228,218); ORANGE=(242,106,46); WARM=(247,245,240); MUTED=(110,108,104)
F="/usr/share/fonts/opentype/inter/"
def f(name, size): return ImageFont.truetype(F+name, size*S)
icon_path, out = sys.argv[1], sys.argv[2]
img = Image.new("RGBA", (W, H), WARM + (255,))
d = ImageDraw.Draw(img)
# dot grid
for x in range(0, W, 28*S):
    for y in range(0, H, 28*S):
        d.ellipse((x-1*S, y-1*S, x+1*S, y+1*S), fill=(226,222,214,255))
# orange glow behind the card
glow = Image.new("RGBA", (W, H), (0,0,0,0))
gd = ImageDraw.Draw(glow)
gd.ellipse((820*S, 60*S, 1300*S, 560*S), fill=ORANGE+(110,))
glow = glow.filter(ImageFilter.GaussianBlur(110*S))
img.alpha_composite(glow)
d = ImageDraw.Draw(img)
# left: icon + wordmark
ic = Image.open(icon_path).convert("RGBA").resize((56*S, 56*S), Image.LANCZOS)
img.alpha_composite(ic, (80*S, 70*S))
x0 = 148*S
d.text((x0, 79*S), "Meet", font=f("InterDisplay-Regular.otf", 34), fill=CHAR)
w = d.textlength("Meet", font=f("InterDisplay-Regular.otf", 34))
d.text((x0 + w, 79*S), "smith", font=f("InterDisplay-Bold.otf", 34), fill=CHAR)
# headline
hf = f("InterDisplay-Black.otf", 72)
y = 172*S
for line, col in (("Your meetings.", CHAR), ("Your Mac.", CHAR), ("Your AI.", ORANGE)):
    d.text((78*S, y), line, font=hf, fill=col)
    y += 80*S
# underline swoosh under "subscription."
d.text((80*S, y + 26*S), "Records any call, transcribes on device, and your AI writes the notes.", font=f("Inter-Medium.otf", 20), fill=MUTED)
# platform pills
px, py = 80*S, y + 74*S
pf = f("Inter-SemiBold.otf", 17)
for label, dark in (("macOS  ·  available", True), ("Windows  ·  soon", False), ("Linux  ·  soon", False)):
    tw = d.textlength(label, font=pf)
    bw = tw + 36*S
    if dark:
        d.rounded_rectangle((px, py, px + bw, py + 38*S), radius=19*S, fill=CHAR)
        d.ellipse((px + 14*S, py + 16*S, px + 20*S, py + 22*S), fill=ORANGE)
        d.text((px + 26*S, py + 9*S), label, font=pf, fill=CREAM)
        bw += 10*S
    else:
        d.rounded_rectangle((px, py, px + bw, py + 38*S), radius=19*S, outline=(200,195,186), width=2*S)
        d.text((px + 18*S, py + 9*S), label, font=pf, fill=CHAR)
    px += bw + 12*S
# right: app card with shadow
cx, cy, cw, ch = 790*S, 92*S, 420*S, 420*S
sh = Image.new("RGBA", (W, H), (0,0,0,0))
ImageDraw.Draw(sh).rounded_rectangle((cx+6*S, cy+18*S, cx+cw+6*S, cy+ch+18*S), radius=26*S, fill=(20,23,28,120))
img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(22*S)))
d = ImageDraw.Draw(img)
d.rounded_rectangle((cx, cy, cx+cw, cy+ch), radius=26*S, fill=CHAR)
# window dots
for i, c in enumerate(((255,95,87),(254,188,46),(40,200,64))):
    d.ellipse((cx+22*S+i*20*S, cy+22*S, cx+34*S+i*20*S, cy+34*S), fill=c)
# REC chip
rf = f("Inter-Bold.otf", 14)
d.rounded_rectangle((cx+cw-118*S, cy+16*S, cx+cw-20*S, cy+42*S), radius=13*S, fill=(52,34,28))
d.ellipse((cx+cw-106*S, cy+25*S, cx+cw-98*S, cy+33*S), fill=ORANGE)
d.text((cx+cw-92*S, cy+21*S), "REC 12:48", font=rf, fill=ORANGE)
# waveform
random.seed(7)
bx = cx + 28*S; mid = cy + 98*S
n = 38
for i in range(n):
    h = (10 + 34 * abs(math.sin(i * 0.55)) * random.uniform(0.5, 1.0)) * S
    col = ORANGE if i in (17, 18) else (120,118,112)
    if i in (16, 19): col = CREAM
    d.rounded_rectangle((bx + i*9.6*S, mid - h, bx + i*9.6*S + 4*S, mid + h), radius=2*S, fill=col)
# transcript lines
nf = f("Inter-Bold.otf", 15); tf = f("Inter-Regular.otf", 15)
ty = cy + 160*S
for who, said, col in (("Dana", "Can we ship the beta on Thursday?", (170,166,158)), ("You", "Yes, if QA signs off by Wednesday.", ORANGE)):
    d.text((cx+28*S, ty), who, font=nf, fill=col)
    d.text((cx+76*S, ty), said, font=tf, fill=CREAM)
    ty += 30*S
# summary card
sx, sy = cx+20*S, cy+236*S
d.rounded_rectangle((sx, sy, cx+cw-20*S, cy+ch-20*S), radius=18*S, fill=CREAM)
d.text((sx+20*S, sy+16*S), "Summary ready", font=f("Inter-Bold.otf", 16), fill=CHAR)
d.ellipse((cx+cw-52*S, sy+20*S, cx+cw-40*S, sy+32*S), fill=ORANGE)
bf = f("Inter-Medium.otf", 14.5)
yy = sy + 52*S
for k, v in (("Decision", "Beta ships Thursday"), ("Action", "QA sign-off by Wednesday"), ("Written by", "your own AI")):
    d.text((sx+20*S, yy), k, font=f("Inter-SemiBold.otf", 14.5), fill=MUTED)
    d.text((sx+118*S, yy), v, font=bf, fill=CHAR)
    yy += 28*S
img.convert("RGB").save(out, optimize=True)
print(out)
