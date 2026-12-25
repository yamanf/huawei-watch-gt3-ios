#!/usr/bin/env python3
"""Draws the watch face "Retro LCD": a 1980s analogue-digital watch with a grey-green LCD, unlit segments
showing faintly, a small LCD dial with hands, and weather as pixel pictures. No brand names or logos.

Usage: python3 tools/make-lcd-face.py [folder for the previews]
"""
import os, sys
import numpy as np
from watchface import *

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INK, GLOW = (24, 30, 26), (150, 172, 132)              # lit segment by day, and on the always-on screen
LCD = [(104, 108), (362, 108), (408, 154), (408, 312), (362, 358), (104, 358), (58, 312), (58, 154)]
DIAL, DIAL_R = (126, 152), 37
SHADOW = 2
PRINT = '/System/Library/Fonts/Supplemental/DIN Condensed Bold.ttf'
MONTHS3 = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC']
LETTERS = {  # 5 x 7 dots, one number per row
    'A': (14, 17, 17, 31, 17, 17, 17), 'B': (30, 17, 17, 30, 17, 17, 30), 'C': (14, 17, 16, 16, 16, 17, 14), 'D': (30, 17, 17, 17, 17, 17, 30),
    'E': (31, 16, 16, 30, 16, 16, 31), 'F': (31, 16, 16, 30, 16, 16, 16), 'G': (14, 17, 16, 23, 17, 17, 14), 'H': (17, 17, 17, 31, 17, 17, 17),
    'I': (14, 4, 4, 4, 4, 4, 14), 'J': (7, 2, 2, 2, 2, 18, 12), 'L': (16, 16, 16, 16, 16, 16, 31), 'M': (17, 27, 21, 21, 17, 17, 17),
    'N': (17, 25, 21, 19, 17, 17, 17), 'O': (14, 17, 17, 17, 17, 17, 14), 'P': (30, 17, 17, 30, 16, 16, 16), 'R': (30, 17, 17, 30, 20, 18, 17),
    'S': (15, 16, 16, 14, 1, 1, 30), 'T': (31, 4, 4, 4, 4, 4, 4), 'U': (17, 17, 17, 17, 17, 17, 14), 'V': (17, 17, 17, 17, 17, 10, 4),
    'W': (17, 17, 17, 21, 21, 27, 17), 'Y': (17, 17, 10, 4, 4, 4, 4)}
CLOUD = ['................', '......####......', '....##....##....', '...#........##..', '..##..........#.', '.#.............#', '.#.............#', '..#############.']
ICONS = {
    'unknown': ['................'] * 6 + ['...##########...'] + ['................'] * 6,
    'sunny': ['.......##.......', '..#....##....#..', '...#........#...', '......####......', '.....######.....', '....########....', '##..########..##',
              '....########....', '.....######.....', '......####......', '...#........#...', '..#....##....#..', '.......##.......'],
    'night': ['......####......', '....###.........', '...###.......#..', '..###.......###.', '..###........#..', '..###...........', '..###...........',
              '..####..........', '...####.....#...', '....########....', '......####......', '................', '................'],
    'overcast': ['.......####.....', '.....##....##...', '....#........##.', '......####.....#', '....########...#', '...###########.#', '..############..',
                 '.##############.', '.##############.', '..############..', '................', '................', '................'],
    'cloudy': ['..........#.....', '......#.......#.', '.........###....', '......####.##...', '....##....####.#', '...#........##..', '..##..........#.',
               '.#.............#', '.#.............#', '..#############.', '................', '................', '................'],
    'rain': CLOUD + ['................', '...#...#...#....', '..#...#...#.....', '.....#...#...#..', '....#...#...#...'],
    'thunder': CLOUD + ['.......##.......', '......##........', '.....#####......', '.......##.......', '......#.........'],
    'snow': CLOUD + ['................', '...#.......#....', '..###..#..###...', '...#..###..#....', '.......#........'],
    'sand': ['......####......', '.....######.....', '....########....', '................', '.#############..', '................', '...############.', '................',
             '.###########....', '................', '....##########..', '................', '................'],
    'haze': ['.......##.......', '..#..........#..', '......####......', '.....######.....', '.#..########..#.', '................', '..############..', '................',
             '.....##########.', '................', '.##########.....', '................', '................'],
    'fog': ['................', '..#####...####..', '................', '.##############.', '................', '...####..######.', '................', '.##############.',
            '................', '..######..####..', '................', '................', '................']}
STEP = ['.##.....', '####....', '####....', '.##..##.', '....####', '.#..####', '##...##.', '........', '.....##.', '.....##.']
PULSE = ['.##.##.', '#######', '#######', '#######', '.#####.', '..###..', '...#...']
SUN = ['.....##.....', '.#...##...#.', '..#......#..', '....####....', '...######...', '.#.######.#.', '............', '############', '............', '...######...']
MOON = ['..###..', '.##....', '##.....', '##.....', '##....#', '.##..##', '..####.']
CELL = ['.#########..', '.#.......#..', '.#.......##.', '.#.......##.', '.#.......#..', '.#########..']


def lit(mask, color):
    """A segment floats above the back of the display, so by day it throws a soft shadow."""
    im = tint(mask, color)
    if color != INK: return im
    under = Image.new('L', mask.size, 0); under.paste(mask.point(lambda a: a * 34 // 255), (SHADOW, SHADOW))
    out = tint(under, INK); out.alpha_composite(im)
    return out


def segments(which, w, h, t):
    """Seven-segment digit in a cell with room for the shadow."""
    k = SS
    m = Image.new('L', ((w + SHADOW + 2) * k, (h + SHADOW + 2) * k), 0); d = ImageDraw.Draw(m)
    g, e, mid = t * .12, t / 2, h / 2
    flat = lambda y: [(e + g, y), (t + g, y - e), (w - t - g, y - e), (w - e - g, y), (w - t - g, y + e), (t + g, y + e)]
    tall = lambda x, a, b: [(x, a + g), (x + e, a + e + g), (x + e, b - e - g), (x, b - g), (x - e, b - e - g), (x - e, a + e + g)]
    shape = {'a': flat(e), 'g': flat(mid), 'd': flat(h - e), 'f': tall(e, e, mid), 'b': tall(w - e, e, mid), 'e': tall(e, mid, h - e), 'c': tall(w - e, mid, h - e)}
    for s in which: d.polygon([((x + 1) * k, (y + 1) * k) for x, y in shape[s]], fill=255)
    return m.resize((w + SHADOW + 2, h + SHADOW + 2), Image.LANCZOS)


DIGITS = ['abcdef', 'bc', 'abged', 'abgcd', 'fgbc', 'afgcd', 'afgedc', 'abc', 'abcdefg', 'abcdfg']
digits = lambda size, color: [lit(segments(s, *size), color) for s in DIGITS]


def dots(rows, size):
    """A pixel picture made of square dots."""
    m = Image.new('L', (len(rows[0]) * size + SHADOW + 2, len(rows) * size + SHADOW + 2), 0); d = ImageDraw.Draw(m)
    for y, row in enumerate(rows):
        for x, c in enumerate(row):
            if c == '#': d.rectangle([1 + x * size, 1 + y * size, x * size + size, y * size + size], fill=255)
    return m


word = lambda text, size: dots(['.'.join(format(LETTERS[c][r], '05b').replace('0', '.').replace('1', '#') for c in text) for r in range(7)], size)


def hand(length, tail, w, color):
    """Pointing to 12, turning point in the middle of the lower part."""
    W, H = w + 6, length + tail + 4
    m = Image.new('L', (W * SS, H * SS), 0); d = ImageDraw.Draw(m); c = W / 2
    d.polygon([(x * SS, y * SS) for x, y in ((c, 1), (c + w / 2, 1 + w), (c + w / 2, H - 2), (c - w / 2, H - 2), (c - w / 2, 1 + w))], fill=255)
    return tint(m.resize((W, H), Image.LANCZOS), color), W // 2, length + 2


# Coastlines as rough longitude/latitude outlines, enough for a map 92 dots wide.
LAND = [
    [(-168, 66), (-156, 71), (-128, 70), (-110, 68), (-95, 72), (-82, 68), (-94, 60), (-92, 57), (-82, 55), (-79, 52), (-77, 62), (-65, 59), (-56, 52), (-66, 49), (-60, 46), (-70, 43), (-76, 36), (-81, 31), (-80, 25), (-84, 30), (-97, 28),
     (-97, 20), (-88, 21), (-84, 11), (-78, 8), (-86, 12), (-96, 15), (-106, 21), (-113, 30), (-117, 33), (-124, 41), (-124, 49), (-135, 58), (-152, 60), (-165, 55), (-158, 59), (-166, 62)],
    [(-78, 8), (-72, 12), (-60, 9), (-50, 1), (-35, -6), (-39, -15), (-41, -22), (-49, -27), (-57, -36), (-62, -40), (-66, -47), (-69, -54), (-74, -50), (-73, -37), (-70, -18), (-81, -5)],
    [(-55, 60), (-44, 60), (-22, 70), (-18, 80), (-35, 83), (-60, 82), (-70, 77), (-54, 70)],
    [(-120, 76), (-95, 80), (-75, 82), (-80, 74), (-100, 74)], [(-88, 72), (-72, 72), (-62, 66), (-74, 64), (-80, 70)],
    [(-9, 43), (-9, 37), (-1, 37), (4, 43), (12, 44), (16, 39), (18, 41), (13, 45), (19, 42), (23, 37), (26, 41), (28, 37), (36, 37), (35, 31), (43, 14), (52, 16), (59, 22), (50, 29), (57, 26), (67, 25), (73, 18), (77, 8), (80, 14), (88, 22),
     (94, 17), (98, 10), (103, 2), (100, 13), (109, 11), (107, 20), (120, 26), (121, 37), (126, 35), (129, 37), (131, 43), (140, 52), (138, 55), (155, 59), (157, 51), (163, 58), (178, 64), (178, 69), (140, 73), (105, 78), (80, 73), (68, 69),
     (45, 67), (30, 71), (15, 69), (5, 61), (8, 57), (13, 55), (18, 60), (23, 66), (22, 60), (28, 59), (20, 54), (9, 54), (0, 49), (-4, 48), (-1, 44)],
    [(-6, 36), (10, 37), (11, 33), (20, 31), (33, 31), (37, 21), (43, 12), (51, 12), (40, -3), (40, -15), (35, -24), (28, -33), (18, -34), (12, -17), (13, -6), (9, 4), (-7, 4), (-17, 14), (-16, 24)],
    [(-5, 50), (1, 51), (-2, 58), (-6, 58), (-9, 52)], [(-24, 66), (-14, 66), (-17, 63), (-23, 63)], [(44, -16), (50, -14), (47, -25), (44, -24)],
    [(131, 32), (136, 34), (141, 36), (143, 43), (140, 43), (138, 37), (131, 34)], [(95, 5), (104, -2), (106, -7), (100, -1)], [(109, 1), (116, 7), (118, 0), (114, -4)], [(106, -6), (115, -7), (114, -9), (106, -8)],
    [(119, -4), (120, 1), (125, 1), (122, -5)], [(120, 18), (125, 11), (126, 6), (121, 13)], [(131, -1), (141, -3), (150, -10), (139, -8)],
    [(114, -22), (122, -17), (130, -12), (136, -12), (140, -17), (142, -11), (147, -19), (153, -27), (150, -37), (143, -39), (136, -34), (129, -32), (115, -35)], [(172, -34), (178, -38), (168, -47), (172, -41)]]


def world():
    """Dotted map; the band of the UTC+3 time zone is drawn full, the rest lighter."""
    W, H, k = 92, 36, 12
    m = Image.new('L', (W * k, H * k), 0); d = ImageDraw.Draw(m)
    for shape in LAND: d.polygon([((x + 172) / 360 * W * k, (84 - y) / 360 * W * k) for x, y in shape], fill=255)
    a = np.asarray(m.resize((W, H), Image.BOX))
    out = Image.new('RGBA', (W * 2, H * 2), (0, 0, 0, 0)); q = ImageDraw.Draw(out)
    for y in range(H):
        for x in range(W):
            if a[y, x] < 118: continue
            here = 26 <= (x + .5) / W * 360 - 172 <= 45
            q.rectangle([x * 2, y * 2, x * 2 + 1, y * 2 + 1], fill=INK + ((255,) if here else (138,)))
    return out


def ring(color):
    r = DIAL_R + 3
    m = Image.new('L', (2 * r * SS, 2 * r * SS), 0); d = ImageDraw.Draw(m)
    c = r * SS
    d.ellipse([c - DIAL_R * SS, c - DIAL_R * SS, c + DIAL_R * SS, c + DIAL_R * SS], outline=255, width=round(1.6 * SS))
    for i in range(12):
        a = math.radians(i * 30); long = 8 if i % 3 == 0 else 5
        p = [(c + math.sin(a) * q * SS, c - math.cos(a) * q * SS) for q in (DIAL_R - 3, DIAL_R - 3 - long)]
        d.line(p, fill=255, width=round((3.2 if i % 3 == 0 else 2) * SS))
    return tint(m.resize((2 * r, 2 * r), Image.LANCZOS), color), r


BIG, SMALL, TEMP_SIZE, INFO, DATE = (43, 63, 9), (22, 33, 5), (13, 22, 3), (12, 21, 3), (12, 21, 3)
XT, YT = (80, 131, 204, 255), 237
XS, YS = (316, 345), 267
STEPS_R, HEART_R, BATTERY_R, YI = 203, 290, 372, 318
TEMP_R, TEMP_Y = 362, 201
MAP_X, MAP_Y, ROW = 186, 116, 202
SUB, SUN_X, SUN_Y = (180, 398, 286, 428), 212, 402      # second small display: the next sunrise or sunset


def case():
    yy, xx = np.mgrid[0:N * 2, 0:N * 2].astype('float32') / 2
    dx, dy = xx - C, yy - C
    r, a = np.hypot(dx, dy), np.arctan2(dx, -dy)
    noise = np.random.default_rng(4).normal(0, 1.1, r.shape).astype('float32')
    v = 27 - dy * .035 + noise                                                     # matt resin
    v = np.where(r > 211, 46 - dy * .11 + 10 * np.cos(a * 2 - .9) + noise, v)       # raised ring
    v = np.where((r > 208.5) & (r < 211), 8, v); v = np.where(r > 230.5, 92 - dy * .2, v)
    im = Image.fromarray(np.clip(np.stack([v, v, v * 1.04], -1), 0, 255).astype('uint8')).convert('RGBA').resize((N * SS, N * SS), Image.BICUBIC)
    d = ImageDraw.Draw(im)
    for i in range(60):
        t = math.radians(i * 6); q = 5 if i % 5 else 11
        d.line([((C + math.sin(t) * p) * SS, (C - math.cos(t) * p) * SS) for p in (226, 226 - q)], fill=(214, 214, 206) if i % 5 == 0 else (128, 128, 126), width=round((2.6 if i % 5 == 0 else 1.3) * SS))
    grow = lambda e: [((C + (x - C) * (1 + e / 175)) * SS, (C + (y - C) * (1 + e / 125)) * SS) for x, y in LCD]
    d.polygon(grow(12), fill=(70, 128, 178)); d.polygon(grow(9.4), fill=(12, 13, 14)); d.polygon(grow(2.5), fill=(4, 5, 5))
    # the display itself: grey green, a little darker under the upper edge
    back = np.zeros((N * SS, N * SS, 3), 'float32'); y = (np.arange(N * SS, dtype='float32') / SS)[:, None]
    back[:] = np.array([176, 188, 158]); back *= (1.03 - np.clip((122 - y) / 60, 0, .24) - (y - 108) * .00035)[..., None]
    m = Image.new('L', im.size, 0); ImageDraw.Draw(m).polygon([(x * SS, q * SS) for x, q in LCD], fill=255)
    im.paste(Image.fromarray(np.clip(back, 0, 255).astype('uint8')).convert('RGBA'), (0, 0), m)

    x0, y0, x1, y1 = SUB
    for e, c in ((6, (70, 128, 178)), (4.4, (12, 13, 14)), (1.4, (4, 5, 5)), (0, (170, 182, 152))):
        d.rounded_rectangle([(x0 - e) * SS, (y0 - e) * SS, (x1 + e) * SS, (y1 + e) * SS], radius=(5 + e) * SS, fill=c)

    def text(s, x, y, size, color, gap=0):
        f = ImageFont.truetype(PRINT, size * SS)
        w = [f.getlength(c) + gap * SS for c in s]; q = x * SS - (sum(w) - gap * SS) / 2
        for c, k in zip(s, w): d.text((q, y * SS), c, font=f, fill=color, anchor='ls'); q += k
    text('ROYALE', 233, 84, 29, (232, 232, 222), 7)
    text('STEPS', 165, 389, 17, (226, 226, 216), 1.4); text('PULSE', 254, 389, 17, (226, 226, 216), 1.4); text('BATT', 333, 389, 17, (226, 226, 216), 1.4)
    return im.resize((N, N), Image.LANCZOS)


sun_x = lambda: [SUN_X + i * (INFO[0] + SHADOW + 2) + 7 * (i > 1) for i in range(4)]


def design():
    f = Face('Retro LCD')
    bg = case()
    ghost = lambda m, x, y: bg.alpha_composite(tint(m.point(lambda a: a * 15 // 255), INK), (x, y))
    eight = lambda size: segments('abcdefg', *size)
    for x in XT: ghost(eight(BIG), x, YT)
    for x in XS: ghost(eight(SMALL), x, YS)
    for right, n in ((STEPS_R, 5), (HEART_R, 3), (BATTERY_R, 3)):
        for i in range(n): ghost(eight(INFO), right - (i + 1) * (INFO[0] + SHADOW + 2), YI)
    for i in range(2): ghost(eight(TEMP_SIZE), TEMP_R - (i + 1) * (TEMP_SIZE[0] + SHADOW + 2), TEMP_Y)
    for x in sun_x(): ghost(eight(INFO), x, SUN_Y)
    d = ImageDraw.Draw(bg)
    for y in (194, 230, 306): d.line([(74, y), (392, y)], fill=INK + (255,), width=2)
    d.line([(247, 200), (247, 224)], fill=(118, 128, 108, 255), width=1)
    bg.alpha_composite(world(), (MAP_X, MAP_Y))
    for x in (211, 298): d.line([(x, 314), (x, 344)], fill=(118, 128, 108, 255), width=1)
    fixed = lambda rows, size, x, y: bg.alpha_composite(lit(dots(rows, size), INK), (x, y))
    fixed(SUN, 2, 184, 404); fixed(['#', '.', '.', '#'], 3, SUN_X + 34, SUN_Y + 6)
    fixed(STEP, 2, 102, 319); fixed(PULSE, 3, 217, 318); fixed(CELL, 2, 303, 323)
    fixed(MOON, 2, 306, 240)
    fixed(['.##.', '#..#', '#..#', '.##.'], 2, TEMP_R + 2, TEMP_Y); bg.alpha_composite(lit(word('C', 3), INK), (TEMP_R + 12, TEMP_Y))

    background, date, time, widgets = [], [], [], []
    for mode, color in ((0, INK), (1, GLOW)):
        if not mode: background.append(el(IMAGE, f.add(bg), 0, 0))
        else:
            black = Image.new('RGBA', (N, N), BLACK + (255,)); q = ImageDraw.Draw(black)
            q.line([(x, y) for x, y in LCD + LCD[:1]], fill=(44, 58, 44), width=2)
            background.append(el(IMAGE, f.add(black), 0, 0, aod=1))
        big, small = [f.add(p) for p in digits(BIG, color)], [f.add(p) for p in digits(DATE, color)]
        days = [f.add(lit(word(w[:3], 3), color)) for w in WEEKDAYS]; months = [f.add(lit(word(w, 3), color)) for w in MONTHS3]
        date += [el(LIST, [days[0]] + days, 74, ROW, WEEKDAY, mode), el(LIST, small[:4], 138, ROW, D10, mode), el(LIST, small, 154, ROW, D1, mode), el(LIST, [months[0]] + months, 182, ROW, MONTH, mode)]
        dial, r = ring(color); time.append(el(IMAGE, f.add(dial), DIAL[0] - r, DIAL[1] - r, aod=mode))
        for value, spec in ((HOUR_HAND, (19, 5, 6)), (MINUTE_HAND, (29, 5, 4))):
            im, px, py = hand(*spec, color); time.append(el(HAND, f.add(im), *DIAL, value, mode, w=px, h=py))
        for x, v, n in zip(XT, (H10, H1, M10, M1), (3, 10, 6, 10)): time.append(el(LIST, big[:n], x, YT, v, mode))
        colon = f.add(lit(dots(['#', '.', '.', '#'], 9), color)); time.append(el(IMAGE, colon, 185, YT + 15, aod=mode))
        if not mode:
            sec = [f.add(p) for p in digits(SMALL, color)]
            time += [el(LIST, sec[:6], XS[0], YS, S10), el(LIST, sec, XS[1], YS, S1)]
    temp, info = [f.add(p) for p in digits(TEMP_SIZE, INK)], [f.add(p) for p in digits(INFO, INK)]
    stroke = Image.new('L', (18, TEMP_SIZE[1] + SHADOW + 2), 0); ImageDraw.Draw(stroke).rectangle([4, TEMP_SIZE[1] // 2, 13, TEMP_SIZE[1] // 2 + 2], fill=255)
    minus = f.add(lit(stroke, INK))
    widgets.append(((254, 196, 140, 32), 21, [el(LIST, [f.add(lit(dots(ICONS[k], 2), INK)) for k in WEATHER], 260, 199, WEATHER_ICON), el(NUMBER, temp, TEMP_R, TEMP_Y, TEMP, align=2, sign=minus)]))
    for box, kind, right, v in (((98, 312, 108, 36), 10, STEPS_R, STEPS), ((214, 312, 80, 36), 11, HEART_R, HEART), ((300, 312, 74, 36), 17, BATTERY_R, BATTERY)):
        widgets.append((box, kind, [el(NUMBER, info, right, YI, v, align=2)]))
    widgets.append(((174, 392, 118, 42), 21, [el(LIST, info, x, SUN_Y, v) for x, v in zip(sun_x(), (SUN_H10, SUN_H1, SUN_M10, SUN_M1))]))
    widgets.append(((304, 230, 104, 36), 25, [text(324, 230, 82, 36, SLEEP, INK)]))      # last night's sleep
    f.groups = [(0, background), (3, widgets), (2, date), (1, time)]
    return f


def main(folder):
    f = design()
    now = values(10, 58, 24, 12, 4, 'cloudy', 15, 15, 10, 6248, 72, 81, 36)
    cover, aod = simulate(f, now), simulate(f, now, 1)
    f.images[0] = cover.resize((250, 250), Image.LANCZOS)
    path = os.path.join(ROOT, 'WatchFaces', 'Retro LCD.hwt')
    package(f, cover, aod, path)
    os.makedirs(folder, exist_ok=True); cover.save(os.path.join(folder, 'kadran.png'))
    cases = [values(20, 8, 28, 8, 1, 'sunny', 38, 0, 0, 28888, 188, 100, 8), values(23, 45, 3, 2, 3, 'night', -13, 0, 0, 12874, 58, 23, 59), values(6, 30, 11, 1, 7, 'snow', -4, 0, 0, 0, 0, 7, 40),
             values(16, 42, 30, 9, 2, 'rain', 9, 0, 0, 7401, 118, 46, 3), values(12, 0, 19, 5, 5, 'thunder', 22, 0, 0, 312, 95, 60, 21), values(9, 15, 6, 6, 6, 'overcast', 11, 0, 0, 88, 61, 55, 12), now]
    sheet = Image.new('RGB', (4 * 480, 2 * 480), (60, 60, 60))
    for i, im in enumerate([simulate(f, c) for c in cases] + [aod]): sheet.paste(im.convert('RGB'), (i % 4 * 480 + 7, i // 4 * 480 + 7))
    sheet.save(os.path.join(folder, 'tum-haller.png'))
    strip = Image.new('RGB', (len(WEATHER) * 60, 56), (176, 188, 158))
    for i, k in enumerate(WEATHER): q = lit(dots(ICONS[k], 3), INK); strip.paste(q, (i * 60 + 4, 6), q)
    strip.resize((strip.width * 2, 112), Image.NEAREST).save(os.path.join(folder, 'hava.png'))
    print(f.title, os.path.getsize(path) // 1024, 'KB,', len(f.images), 'pictures, binary', len(binary(f)) // 1024, 'KB')


if __name__ == '__main__': main(sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'build', 'retro-lcd'))
