#!/usr/bin/env python3
"""Draws the watch faces "Altın Klasik" and "Yeşil Klasik": a gold dress watch, and one with a green dial,
Roman numerals and set stones. Both have the day at 12 and the date at 3, small figures and fine line drawings.

usage: python3 tools/make-classic-face.py [preview folder]      (needs Pillow and numpy; uses fonts that come with macOS)
"""
import os, random, sys
import numpy as np
from watchface import *

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SUP = '/System/Library/Fonts/Supplemental/'
SERIF = (SUP + 'Baskerville.ttc', 4)
GREEN = False
PENCIL, BROWN, INK, PAPER = (46, 31, 14), (46, 31, 14), (30, 22, 14), (250, 243, 224)
AOD = (176, 138, 66)
R_DIAL = 211


def polar(r, deg, cx=C, cy=C): a = math.radians(deg); return cx + r * math.sin(a), cy - r * math.cos(a)


def big(size, fill=(0, 0, 0, 0)): return Image.new('RGBA', (size[0] * SS, size[1] * SS), fill)


def small(im): return im.resize((im.width // SS, im.height // SS), Image.LANCZOS)


def grain(size, seed, low=.62):
    """Paper texture: pencil leaves little gaps."""
    g = np.random.default_rng(seed).normal(0, 1, (size[1] // 2 + 1, size[0] // 2 + 1))
    g = np.clip((g + 1.9) / 2.2, 0, 1) * (1 - low) + low
    return Image.fromarray((g * 255).astype('uint8')).resize(size, Image.BILINEAR)


def font(size, face=None): f = face or SERIF; return ImageFont.truetype(f[0], round(size * SS), index=f[1])


def figure(c, size, color):
    """A digit in a cell as wide as the font's own, so numbers are spaced as the typeface wants."""
    f = font(size)
    boxes = [f.getbbox(q, anchor='ls') for q in '0123456789']
    top, bottom = min(b[1] for b in boxes) - SS, max(b[3] for b in boxes) + SS
    w, h = math.ceil(max(f.getlength(q) for q in '0123456789') / SS + .6) * SS, math.ceil((bottom - top) / SS) * SS
    m = Image.new('L', (w, h), 0)
    b = f.getbbox(c, anchor='ls')
    ImageDraw.Draw(m).text(((w - b[2] - b[0]) / 2, -top), c, font=f, fill=255, anchor='ls')
    return tint(small(ImageChops.multiply(m, grain(m.size, hash_of(c), .78))), color)


def hash_of(t): return sum(ord(c) * 31 ** i for i, c in enumerate(t)) % 9973


class Sketch:
    """Lines as a pencil draws them: twice, never quite the same."""
    def __init__(self, w, h, seed, scale=1.0, margin=0):
        self.o = margin
        self.m, self.s, self.r = Image.new('L', (w * SS, h * SS), 0), scale * SS, random.Random(seed)
        self.d = ImageDraw.Draw(self.m)

    def path(self, pts, width=1.45, twice=False, wobble=.12, dark=255):
        for k in range(2 if twice else 1):
            q = [((x + self.o + self.r.uniform(-wobble, wobble)) * self.s, (y + self.o + self.r.uniform(-wobble, wobble)) * self.s) for x, y in pts]
            layer = Image.new('L', self.m.size, 0); d = ImageDraw.Draw(layer)
            w = width * self.s * (1 if k == 0 else .6)
            d.line(q, fill=dark if k == 0 else int(dark * .7), width=max(1, int(w)), joint='curve')
            self.m = ImageChops.lighter(self.m, layer)

    def arc(self, cx, cy, r, a0, a1, **kw):
        n = max(8, int(abs(a1 - a0) / 9))
        self.path([polar(r, a0 + (a1 - a0) * i / n, cx, cy) for i in range(n + 1)], **kw)

    def shade(self, inside, box, gap=2.6, dark=150):
        """Slanted hatching inside a shape given as a function."""
        x0, y0, x1, y1 = box
        c = x0 + y0
        while c < x1 + y1:
            run = []
            for i in range(int((y1 - y0) * 2) + 1):
                y = y0 + i / 2; x = c - y
                if x0 <= x <= x1 and inside(x, y): run.append((x, y))
                elif len(run) > 2: self.path([run[0], run[-1]], width=.8, twice=False, dark=dark); run = []
                else: run = []
            if len(run) > 2: self.path([run[0], run[-1]], width=.8, twice=False, dark=dark)
            c += gap

    def done(self, color=None): color = color or PENCIL; return tint(small(ImageChops.multiply(self.m, grain(self.m.size, 5))), color)


def weather(kind):
    """80 x 63 drawing"""
    s = Sketch(80, 63, hash_of(kind), 1.18, 2.2)
    circle = lambda cx, cy, r: (lambda x, y: (x - cx) ** 2 + (y - cy) ** 2 < r * r)

    def sun(cx, cy, r, rays=range(0, 360, 45)):
        s.arc(cx, cy, r, 0, 372); s.shade(lambda x, y: circle(cx, cy, r - 1)(x, y) and x + y > cx + cy, (cx - r, cy - r, cx + r, cy + r))
        for a in rays: s.path([polar(r + 4, a, cx, cy), polar(r + 9 + (a % 90) / 22, a, cx, cy)], width=1.25)

    def cloud(cx, cy, k=1.0, shade=True):
        balls = [(-15, 2, 8), (-4, -6, 11), (11, -1, 9)]
        # Clear what lies behind the cloud first
        d = ImageDraw.Draw(s.m); cx, cy = cx + s.o, cy + s.o
        for x, y, r in balls: d.ellipse([(cx + (x - r) * k) * s.s, (cy + (y - r) * k) * s.s, (cx + (x + r) * k) * s.s, (cy + (y + r) * k) * s.s], fill=0)
        d.rectangle([(cx - 15 * k) * s.s, cy * s.s, (cx + 12 * k) * s.s, (cy + 10 * k) * s.s], fill=0)
        cx, cy = cx - s.o, cy - s.o
        s.arc(cx - 15 * k, cy + 2 * k, 8 * k, 180, 368); s.arc(cx - 4 * k, cy - 6 * k, 11 * k, -72, 72); s.arc(cx + 11 * k, cy - 1 * k, 9 * k, 12, 180)
        s.path([(cx - 15 * k, cy + 10 * k), (cx, cy + 9.6 * k), (cx + 11 * k, cy + 8.4 * k)])
        if shade: s.shade(lambda x, y: y > cy + 2.5 * k and y < cy + 8 * k and abs(x - cx + 2 * k) < 17 * k, (cx - 22 * k, cy, cx + 20 * k, cy + 9 * k), 2.6, 140)

    if kind == 'sunny': sun(32, 25, 10)
    elif kind == 'night':
        s.arc(32, 25, 15, -10, 190 + 20); s.arc(24.5, 21.5, 13.6, 25, 148)
        s.shade(lambda x, y: circle(32, 25, 14)(x, y) and not circle(24.5, 21.5, 14.6)(x, y), (16, 8, 48, 42), 3)
        for x, y in ((12, 14), (18, 36), (55, 11)): s.path([(x - 2.6, y), (x + 2.6, y)], width=1.2); s.path([(x, y - 2.6), (x, y + 2.6)], width=1.2)
    elif kind == 'cloudy': sun(41, 17, 8, (0, 45, 90, 135, 315)); cloud(29, 31, 1.05)
    elif kind == 'overcast': cloud(41, 18, .8, False); cloud(27, 31, 1.1)
    elif kind in ('rain', 'thunder', 'snow'):
        cloud(33, 20, 1.0)
        if kind == 'rain':
            for x, y in ((19, 34), (28, 37), (37, 34), (46, 36)): s.path([(x, y), (x - 3.5, y + 9)], width=1.35)
        elif kind == 'thunder': s.path([(36, 28), (28, 38), (34, 38), (28, 49)], width=1.35)
        else:
            for x, y in ((20, 37), (32, 41), (44, 37)):
                for a in (0, 60, 120): s.path([polar(4, a, x, y), polar(-4, a, x, y)], width=1.2, twice=False)
    elif kind == 'unknown':
        s.path([(22, 25), (42, 25)], width=2)
    else:
        if kind != 'fog': sun(32, 17, 8, (0, 45, 90, 270, 315))
        for i, (a, b) in enumerate(((12, 48), (18, 54), (10, 44))):
            y = (30 if kind != 'fog' else 16) + i * (7 if kind != 'fog' else 9)
            s.path([(a + (b - a) * t / 8, y + 1.5 * math.sin(t * 1.6 + i)) for t in range(9)], width=1.45)
    return s.done()


def mini(kind):
    """22 x 20 drawing"""
    s = Sketch(25, 23, hash_of(kind), 1.14)
    if kind == 'heart':
        s.path([(11, 17.5), (4, 10), (3, 6), (6, 3), (9.4, 3.8), (11, 7), (12.6, 3.8), (16, 3), (19, 6), (18, 10), (11, 17.5)], width=1.25)
        s.shade(lambda x, y: x > 11 and y < 25 - x and y > 6, (11, 5, 18, 14), 2.8)
    elif kind == 'steps':
        for x, y in ((6.5, 11.5), (15, 7.5)):
            s.path([(x + 3 * math.sin(t * .7), y - 4.4 * math.cos(t * .7)) for t in range(10)], width=1.25)
            s.arc(x, y + 6.6, 1.7, 0, 370, width=1.2)
    else:
        s.path([(2, 5), (18, 5), (18, 15), (2, 15), (2, 5)], width=1.25); s.path([(20, 8), (20, 12)], width=1.45)
    return s.done()


def horizon():
    """32 x 24 drawing: the sun half above the horizon, for sunrise and sunset alike"""
    s = Sketch(32, 24, 77)
    s.arc(16, 17, 6.5, -90, 90, width=1.3)
    s.shade(lambda x, y: (x - 16) ** 2 + (y - 17) ** 2 < 30 and y < 16.5 and x + y > 32, (9, 10, 23, 17), 2.6)
    for a in (-72, -36, 0, 36, 72): s.path([polar(9.5, a, 16, 17), polar(13.5, a, 16, 17)], width=1.2)
    s.path([(3, 17.4), (29, 17.4)], width=1.35); s.path([(9, 21), (23, 21)], width=1.15)
    return s.done()


def gold(x, y, light): return tuple(int(max(0, min(255, c * light))) for c in (222, 181, 104))


def dial():
    n = N * SS
    yy, xx = np.mgrid[0:n, 0:n].astype('float32'); xx = (xx + .5) / SS - C; yy = (yy + .5) / SS - C
    r, a = np.hypot(xx, yy), np.degrees(np.arctan2(xx, -yy)) % 360
    rad = np.radians(a)
    # Brushed from the centre: the light sits in two opposite fans
    light = .93 + .15 * np.cos(2 * (rad - math.radians(-38))) + .045 * np.cos(4 * (rad - math.radians(20)))
    streaks = np.random.default_rng(3).normal(0, 1, 2880); streaks = np.convolve(np.r_[streaks, streaks[:8]], np.ones(5) / 5, 'same')[:2880]
    light += .022 * streaks[(a * 8).astype(int) % 2880]
    light *= 1 - .16 * np.clip((r - 120) / 95, 0, 1) ** 2
    base = np.array([229, 190, 116], 'float32')
    img = base[None, None] * light[..., None]
    # Fluted bezel
    flutes = 96
    t = (a / 360 * flutes) % 1
    tri = np.where(t < .5, 1.22 - .5 * t, .42 + .5 * t)
    b = (tri * (.86 + .3 * np.cos(rad - math.radians(-35))))[..., None] * np.array([218, 170, 88], 'float32')
    ring = (r > R_DIAL + 4) & (r < 232.5)
    if GREEN:
        glow = np.clip(1 - (r / 205) ** 1.7, 0, 1) * (.9 + .32 * np.cos(2 * (rad - math.radians(-50))) + .1 * np.cos(3 * rad)) + .012 * streaks[(a * 8).astype(int) % 2880]
        img = np.clip(glow, 0, 1.3)[..., None] * np.array([10, 128, 62], 'float32') + np.array([2, 9, 6], 'float32')
        b = stones(r, a)
    img = np.where(ring[..., None], b, img)
    rim = (r > R_DIAL) & (r <= R_DIAL + 4)
    img = np.where(rim[..., None], np.array([92, 62, 26], 'float32') * (1.1 + .5 * np.cos(rad - math.radians(140)))[..., None], img)
    img = np.where((r >= 232.5)[..., None], 0, img)
    im = Image.fromarray(np.clip(img, 0, 255).astype('uint8')).convert('RGBA')
    d = ImageDraw.Draw(im)
    p = lambda *q: [(x * SS, y * SS) for x, y in q]
    for i in range(60):
        if i % 5: d.line(p(polar(204 if GREEN else 199, i * 6), polar(209 if GREEN else 206, i * 6)), fill=PENCIL if GREEN else INK, width=int(1.3 * SS))
    if GREEN:
        # XI is narrower and moves a little away from the day window
        for h, t in ((1, 'I'), (2, 'II'), (4, 'IV'), (5, 'V'), (6, 'VI'), (7, 'VII'), (8, 'VIII'), (9, 'IX'), (10, 'X'), (11, 'XI')): numeral(im, t, h * 30 - 2.4 * (h == 11))
        return im
    for h in range(12):
        if h in (0, 3): continue
        batons(d, h * 30, 171 if h % 3 else 165, 206, 9)
    return im


def stones(r, a):
    """Baguette-cut stones side by side, each with its own light."""
    n = 60
    rng = np.random.default_rng(12)
    i, t = (a / 360 * n).astype(int) % n, (a / 360 * n) % 1
    depth = (r - R_DIAL - 4) / (232.5 - R_DIAL - 4)
    v = rng.uniform(.72, 1.0, n)[i]
    v = np.where(t < .28, v * 1.12, np.where(t > .74, v * .66, v * rng.uniform(.8, 1.1, n)[i]))      # side facets
    v = np.where(depth < .26, v * .74, np.where(depth > .78, v * 1.1, v))                             # inner and outer facet
    img = np.clip(v, 0, 1.08)[..., None] * np.array([228, 236, 240], 'float32')
    gap = (t < .06) | (t > .94)
    img = np.where(gap[..., None], np.array([92, 78, 46], 'float32'), img)
    rim = (depth < .1) | (depth > .92)
    return np.where(rim[..., None], np.array([206, 162, 84], 'float32'), img)


def numeral(im, text, deg):
    """A gold Roman numeral standing on the side of the centre."""
    f = font(37)
    b = f.getbbox(text, anchor='ls')
    w, h = b[2] - b[0] + 8 * SS, b[3] - b[1] + 8 * SS
    m = Image.new('L', (w, h), 0)
    ImageDraw.Draw(m).text((4 * SS - b[0], 4 * SS - b[1]), text, font=f, fill=255, anchor='ls', stroke_width=SS // 3)
    m = m.resize((round(w * (.62 if text == 'XI' else .74)), h), Image.LANCZOS); w = m.width
    shine = np.linspace(1.12, .8, h)[:, None, None] * np.array([240, 200, 122], 'float32')
    plate = Image.fromarray(np.clip(np.broadcast_to(shine, (h, w, 3)), 0, 255).astype('uint8')).convert('RGBA'); plate.putalpha(m)
    side = 2 * max(w, h)
    q = Image.new('RGBA', (side, side), (240, 200, 122, 0)); q.paste(plate, ((side - w) // 2, (side - h) // 2))
    q = q.rotate(-deg, Image.BICUBIC)
    x, y = polar(188, deg)
    im.alpha_composite(q, (round(x * SS - side / 2), round(y * SS - side / 2)))


def batons(d, deg, r0, r1, w, line=True):
    a = math.radians(deg); u, n = (math.sin(a), -math.cos(a)), (math.cos(a), math.sin(a))
    q = lambda r, o: ((C + u[0] * r + n[0] * o) * SS, (C + u[1] * r + n[1] * o) * SS)
    d.polygon([q(r0 - 1.3, -w / 2 - 1.3), q(r0 - 1.3, w / 2 + 1.3), q(r1 + 1.3, w / 2 + 1.3), q(r1 + 1.3, -w / 2 - 1.3)], fill=(84, 56, 22))
    d.polygon([q(r0, -w / 2), q(r0, 0), q(r1, 0), q(r1, -w / 2)], fill=(255, 236, 184))
    d.polygon([q(r0, 0), q(r0, w / 2), q(r1, w / 2), q(r1, 0)], fill=(186, 136, 62))


def arc_shape(r0, r1, half, inset=0):
    pts = [polar(r1 - inset, -half + i * half / 30) for i in range(61)] + [polar(r0 + inset, half - i * half / 30) for i in range(61)]
    return pts


DAY_SIZE, DATE_SIZE, CLOCK_SIZE, SMALL_SIZE, TEMP_SIZE = 22, 34, 37, 27, 39
DAY_R, DAY_H, DAY_HALF = 184, 31, 26.5                 # the arched window


def day_word(text, color, size=None):
    """The word bent along the window; the picture covers the whole window."""
    f = font(size or DAY_SIZE)
    gap = 1.4 * SS
    widths = [f.getlength(c) for c in text]
    total = sum(widths) + gap * (len(text) - 1)
    # A long word is narrowed until it leaves some paper at both ends of the window
    k = min(1, 2 * math.radians(DAY_HALF) * (DAY_R - DAY_H / 2) * SS * .92 / total)
    widths, gap, total = [w * k for w in widths], gap * k, total * k
    cap = -f.getbbox('A', anchor='ls')[1]
    base = DAY_R * SS - cap / 2
    im = Image.new('L', (N * SS, 130 * SS), 0)
    x = -total / 2
    for c, w in zip(text, widths):
        a = math.degrees((x + w / 2) / (DAY_R * SS))
        g = Image.new('L', (int(w / k) + 24 * SS, 60 * SS), 0)
        ImageDraw.Draw(g).text((g.width / 2, 40 * SS), c, font=f, fill=255, anchor='ms')
        g = g.resize((round(g.width * k), g.height), Image.LANCZOS)
        g2 = Image.new('L', (g.width * 2, g.width * 2 + 80 * SS), 0); g2.paste(g, (g.width // 2, g2.height // 2 - 40 * SS))
        g2 = g2.rotate(-a, Image.BICUBIC)
        px, py = C * SS + base * math.sin(math.radians(a)), C * SS - base * math.cos(math.radians(a))
        at = (round(px - g2.width / 2), round(py - g2.height / 2))
        layer = Image.new('L', im.size, 0); layer.paste(g2, at)
        im = ImageChops.lighter(im, layer)
        x += w + gap
    return tint(small(im), color), total / SS


def date_digit(c, color):
    return figure(c, DATE_SIZE, color)


def hand(length, tail, w, outline=None):
    W = w + 6; W += W % 2 == 0
    im = big((W, length + tail + 2)); d = ImageDraw.Draw(im); m = W / 2
    k = lambda *v: [q * SS for q in v]
    if outline:                                      # always-on display: only the contour
        d.rounded_rectangle(k(m - w / 2, 1, m + w / 2, length - 12), radius=1.5 * SS, outline=outline, width=int(1.8 * SS))
        d.line(k(m, length - 12, m, length + tail), fill=outline, width=2 * SS)
    else:
        d.rectangle(k(m - w / 2 - 1.6, 0, m + w / 2 + 1.6, length + tail + 1.6), fill=(58, 38, 16))
        d.rectangle(k(m - w / 2, 1.6, m, length + tail), fill=(255, 238, 190)); d.rectangle(k(m, 1.6, m + w / 2, length + tail), fill=(196, 146, 70))
        d.rectangle(k(m - w * .17, 9, m + w * .17, length - 24), fill=INK)
    return small(im), W // 2, length


def second_hand():
    im = big((11, 238)); d = ImageDraw.Draw(im); k = lambda *v: [q * SS for q in v]
    c = (236, 200, 124) if GREEN else (74, 46, 18)
    d.rectangle(k(4.3, 0, 6.7, 236), fill=c); d.rectangle(k(4.0, 196, 7.0, 236), fill=c)
    return small(im), 5, 192


def design(green=False, sweep=False):
    global GREEN, PENCIL, DAY_HALF
    GREEN, PENCIL, DAY_HALF = green, (244, 222, 164) if green else BROWN, 24.6 if green else 26.5
    f = Face(('Yeşil Klasik' if green else 'Altın Klasik') + (' Akan' if sweep else ''))
    bg = dial(); d = ImageDraw.Draw(bg); sc = lambda pts: [(x * SS, y * SS) for x, y in pts]
    d.polygon(sc(arc_shape(DAY_R - DAY_H / 2 - 2.5, DAY_R + DAY_H / 2 + 2.5, DAY_HALF + .8)), fill=(98, 66, 28))
    d.polygon(sc(arc_shape(DAY_R - DAY_H / 2, DAY_R + DAY_H / 2, DAY_HALF)), fill=PAPER)
    wx, wy, ww, wh = 356, C - 20, 50, 40              # date window at 3
    d.rounded_rectangle([(wx - 2.5) * SS, (wy - 2.5) * SS, (wx + ww + 2.5) * SS, (wy + wh + 2.5) * SS], radius=4 * SS, fill=(98, 66, 28))
    d.rounded_rectangle([wx * SS, wy * SS, (wx + ww) * SS, (wy + wh) * SS], radius=2 * SS, fill=PAPER)
    bg = small(bg)

    digits = '0123456789'
    put = lambda color, size: [f.add(figure(c, size, color)) for c in digits]
    # Small digital time under the centre
    clock, night_clock = put(PENCIL, CLOCK_SIZE), put(AOD, CLOCK_SIZE)
    cell, colon, ty = f.pic(clock[0]).width, 10, 268
    tx = C - (4 * cell + colon) // 2
    xs = [tx, tx + cell, tx + 2 * cell + colon, tx + 3 * cell + colon]
    ch = f.pic(clock[0]).height

    def dots(color):
        im = Image.new('L', (colon * SS, ch * SS), 0); q = ImageDraw.Draw(im)
        for y in (.38, .8): q.ellipse([(colon / 2 - 2.1) * SS, (ch * y - 2.1) * SS, (colon / 2 + 2.1) * SS, (ch * y + 2.1) * SS], fill=255)
        return tint(small(im), color)
    bg.alpha_composite(dots(PENCIL), (tx + 2 * cell, ty))
    # Pencil drawings with their numbers: steps, heart, battery
    ry, cols = 317, (C - 72, C, C + 72)
    for x, k in zip(cols, ('steps', 'heart', 'battery')): bg.alpha_composite(mini(k), (x - 12, ry))
    background = [el(IMAGE, f.add(bg), 0, 0)]
    dark = big((N, N), BLACK + (255,)); q = ImageDraw.Draw(dark)
    for h in range(12):
        if h not in (0, 3): q.line(sc([polar(178, h * 30), polar(206, h * 30)]), fill=AOD, width=3 * SS)
    dark = small(dark); dark.alpha_composite(dots(AOD), (tx + 2 * cell, ty))
    background.append(el(IMAGE, f.add(dark), 0, 0, aod=1))

    tens = put(PENCIL, SMALL_SIZE)
    warm = put(PENCIL, TEMP_SIZE)
    minus = lambda size, w, h: (lambda s: (s.path([(1.5, h * .58), (w - 3.5, h * .58)], width=size, wobble=0), s.done())[1])(Sketch(w, h, 4))
    th = f.pic(warm[0]).height
    degree = Sketch(14, th, 8); degree.arc(6, 6.2, 3.7, 0, 372, width=1.5)
    iy = 122
    icons = [f.add(weather(k)) for k in WEATHER]
    temp_y = iy + 29 - th // 2
    widgets = [((145, iy - 2, 172, 64), 21, [el(LIST, icons, 144, iy - 2, WEATHER_ICON), el(NUMBER, warm, 302, temp_y, TEMP, align=2, sign=f.add(minus(2.2, 16, th))), el(IMAGE, f.add(degree.done()), 303, temp_y)])]
    ny = ry + 26 + f.pic(tens[0]).height // 2
    for x, k, v in zip(cols, (10, 11, 17), (STEPS, HEART, BATTERY)): widgets.append(((x - 34, ry, 68, 54), k, [el(NUMBER, tens, x, ny, v, align=1)]))

    # The next sunrise or sunset, opposite the date window
    sw, sh, sx, gap = f.pic(tens[0]).width, f.pic(tens[0]).height, 116, 7
    sy = C - sh // 2
    dots2 = Image.new('L', (gap * SS, sh * SS), 0); q = ImageDraw.Draw(dots2)
    for y in (.38, .8): q.ellipse([(gap / 2 - 1.6) * SS, (sh * y - 1.6) * SS, (gap / 2 + 1.6) * SS, (sh * y + 1.6) * SS], fill=255)
    widgets.append(((78, C - 24, 110, 48), 21, [el(IMAGE, f.add(horizon()), 81, C - 13), el(IMAGE, f.add(tint(small(dots2), PENCIL)), sx + 2 * sw, sy)]
                    + [el(LIST, tens, sx + i * sw + gap * (i > 1), sy, v) for i, v in enumerate((SUN_H10, SUN_H1, SUN_M10, SUN_M1))]))

    # Last night's sleep, on the other side of the small time
    moon = big((22, 22)); q = ImageDraw.Draw(moon)
    q.ellipse([2 * SS, 2 * SS, 20 * SS, 20 * SS], fill=PENCIL + (255,)); q.ellipse([8 * SS, -1 * SS, 24 * SS, 15 * SS], fill=PENCIL + (0,))
    widgets.append(((294, 266, 114, 36), 25, [el(IMAGE, f.add(small(moon)), 296, 273), text(318, 266, 88, 36, SLEEP, PENCIL)]))

    date, limit = [], 2 * math.radians(DAY_HALF) * (DAY_R - DAY_H / 2)
    for mode, a, b in ((0, INK, INK), (1, AOD, AOD)):
        words = []
        for w in WEEKDAYS:
            im, width = day_word(w, a)
            assert width < limit - 5, (w, width, limit)
            words.append(f.add(im.crop((103, 28, 363, 108))))
        date.append(el(LIST, [words[0]] + words, 103, 28, WEEKDAY, mode))
        num = [f.add(date_digit(c, b)) for c in digits]
        date += [el(LIST, num[:4], wx + ww // 2 - f.pic(num[0]).width, C - f.pic(num[0]).height // 2, D10, mode), el(LIST, num, wx + ww // 2, C - f.pic(num[0]).height // 2, D1, mode)]

    time = []
    for mode, n in ((0, clock), (1, night_clock)):
        for x, v, count in zip(xs, (H10, H1, M10, M1), (3, 10, 6, 10)): time.append(el(LIST, n[:count], x, ty, v, mode))
        for value, spec in ((HOUR_HAND, (112, 26, 13)), (MINUTE_HAND, (172, 30, 10))):
            im, px, py = hand(*spec, outline=AOD if mode else None)
            time.append(el(HAND, f.add(im), C, C, value, mode, w=px, h=py))
        if not mode:
            im, px, py = second_hand(); time.append(el(HAND, f.add(im), C, C, SWEEP_HAND if sweep else SECOND_HAND, w=px, h=py))
        cap = big((23, 23)); q = ImageDraw.Draw(cap)
        q.ellipse([SS, SS, 22 * SS, 22 * SS], fill=(58, 38, 16) if not mode else AOD); q.ellipse([3 * SS, 3 * SS, 20 * SS, 20 * SS], fill=(232, 192, 114) if not mode else BLACK)
        time.append(el(IMAGE, f.add(small(cap)), C - 11, C - 11, aod=mode))
    f.groups = [(0, background), (3, widgets), (2, date), (1, time)]
    return f


def main(folder, green, sweep=False):
    f = design(green, sweep)
    now = values(10, 9, 24, 12, 4, 'cloudy', 14, 15, 10, 6248, 72, 81, 36)
    cover, aod = simulate(f, now), simulate(f, now, 1)
    f.images[0] = cover.resize((250, 250), Image.LANCZOS)
    path = os.path.join(ROOT, 'WatchFaces', ('Yesil' if green else 'Altin') + ' Klasik%s.hwt' % (' Akan' if sweep else ''))
    package(f, cover, aod, path, '2.8.1' if sweep else '2.1.2')
    os.makedirs(folder, exist_ok=True)
    cover.save(os.path.join(folder, 'kadran.png')); aod.save(os.path.join(folder, 'surekli-ekran.png'))
    cases = [now, values(13, 50, 1, 5, 6, 'sunny', 27, 31, 19, 312, 64, 100, 8), values(22, 14, 13, 2, 3, 'night', -3, 4, -11, 12874, 58, 23, 50), values(16, 42, 28, 9, 2, 'rain', 9, 12, 8, 7401, 118, 46, 3),
             values(20, 0, 8, 8, 1, 'thunder', 22, 26, 20, 20650, 95, 7, 21), values(9, 10, 11, 1, 7, 'snow', -12, -10, -15, 0, 0, 60, 40), values(12, 50, 30, 3, 5, 'overcast', 11, 13, 8, 5005, 80, 35, 15),
             values(10, 12, 19, 7, 6, 'sand', 38, 41, 28, 999, 72, 72, 55), values(8, 5, 6, 6, 2, 'haze', 20, 24, 16, 3456, 66, 90, 33), values(1, 48, 22, 11, 7, 'fog', 6, 11, 3, 88, 61, 55, 24), values(23, 8, 20, 4, 1, 'unknown', 0, 0, 0, 8888, 70, 14, 44)]
    sheet = Image.new('RGB', (4 * 480, 3 * 480), (60, 60, 60))
    for i, im in enumerate([simulate(f, c) for c in cases] + [aod]): sheet.paste(im.convert('RGB'), (i % 4 * 480 + 7, i // 4 * 480 + 7))
    sheet.save(os.path.join(folder, 'tum-haller.png'))
    print(f.title, os.path.getsize(path) // 1024, 'KB,', len(f.images), 'pictures, binary', len(binary(f)) // 1024, 'KB')


if __name__ == '__main__':
    folder = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'build', 'klasik-kadran')
    main(os.path.join(folder, 'altin'), False)
    main(os.path.join(folder, 'yesil'), True)
