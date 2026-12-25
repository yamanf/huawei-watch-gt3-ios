"""Writes watch faces for the GT 3 (466x466, HWHD09): the pictures, the binary the watch reads and the .hwt package.

A face is one list of elements. simulate() draws the same list, so a preview shows what the watch is told to draw.
Used by the make-*-face.py scripts next to it. Needs Pillow.
"""
import hashlib, io, math, re, struct, zipfile
from PIL import Image, ImageChops, ImageDraw, ImageFont

N, C, SS = 466, 233, 4
BLACK = (0, 0, 0)
WEEKDAYS = ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY', 'SUNDAY']
# Order of the pictures for value 53 (Huawei's design guide for GT faces)
WEATHER = ['unknown', 'sunny', 'night', 'overcast', 'cloudy', 'rain', 'thunder', 'snow', 'sand', 'haze', 'fog']

# Value codes
STEPS, HEART, TEMP, BATTERY, HIGH, LOW = 0, 2, 4, 9, 20, 21
MONTH, WEEKDAY, WEATHER_ICON, H10, H1, M10, M1, D10, D1 = 51, 52, 53, 59, 60, 61, 62, 70, 71
S10, S1 = 63, 64
# The next sunrise or sunset, whichever comes first (seen in published Fit 3 faces; the watch needs the 8-day forecast for it)
SUN_H10, SUN_H1, SUN_M10, SUN_M1 = 135, 136, 137, 138
STEPS_RATIO, BATTERY_RATIO, HOUR_HAND, MINUTE_HAND, SECOND_HAND = 161, 163, 150, 153, 154
# Seen in published faces, used for sweeping seconds (faces of version 2.8.1). On a GT 3 (face engine 2.2) the hand stands still, sent as version 1.0.0 or 2.8.1
SWEEP_HAND = 542
# Last night's sleep. Only a text layer shows it: with pictures of digits the GT 3 leaves the place empty
SLEEP = 142
TEXT, IMAGE, LIST, NUMBER, HAND, BAR = 0, 1, 2, 3, 5, 6
FONT_SMALL, FONT_MEDIUM, FONT_LARGE = 146, 163, 127     # fonts of the watch


def el(kind, names, x, y, value=None, aod=0, align=0, sign=None, w=0, h=0):
    """For a hand x, y is the point it turns around, w, h the same point inside its picture (which points to 12)."""
    return dict(kind=kind, names=names if isinstance(names, list) else [names], x=x, y=y, value=value, aod=aod, align=align, sign=sign, w=w, h=h)


def text(x, y, w, h, value, color, font=FONT_SMALL):
    """The watch writes the value itself, centred in the box. Works inside a widget only."""
    return dict(el(TEXT, [], x, y, value, w=w, h=h, sign=font), color=color)


def tint(mask, color):
    im = Image.new('RGBA', mask.size, color + (0,))
    im.putalpha(mask)
    return im


class Face:
    def __init__(self, title):
        self.title, self.images, self.groups = title, [None], []       # picture 1 is the thumbnail

    def add(self, im):
        self.images.append(im.convert('RGBA'))
        return len(self.images)

    def pic(self, n): return self.images[n - 1]


# ---------- drawing it like the watch ----------
def simulate(f, v, aod=0):
    im = Image.new('RGBA', (N, N), BLACK + (255,))
    flat = [e for _, g in f.groups for e in g]
    for e in [x for y in flat for x in (y[2] if isinstance(y, tuple) else [y])]:
        if e['aod'] != aod: continue
        if e['kind'] == TEXT:     # only a guess of the watch's own font and wording
            ImageDraw.Draw(im).text((e['x'] + e['w'] / 2, e['y'] + e['h'] / 2), str(v[e['value']]), fill=e['color'], anchor='mm',
                                    font=ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial.ttf', 23))
            continue
        p, x, y = f.pic(e['names'][0]), e['x'], e['y']
        if e['kind'] == LIST: p = f.pic(e['names'][v[e['value']]])
        elif e['kind'] == BAR:
            p = p.crop((0, 0, max(1, round(e['w'] * v[e['value']] / 100)), e['h']))
        elif e['kind'] == HAND:
            q = Image.new('RGBA', (N, N), (0, 0, 0, 0)); q.paste(p, (x - e['w'], y - e['h']))
            im.alpha_composite(q.rotate(-v[e['value']], Image.BICUBIC, center=(x + .5, y + .5)))
            continue
        elif e['kind'] == NUMBER:
            n = v[e['value']]
            parts = ([f.pic(e['sign'])] if n < 0 else []) + [f.pic(e['names'][int(c)]) for c in str(abs(n))]
            w, h = sum(q.width for q in parts), parts[-1].height
            if e['align'] == 1: x, y = x - w // 2, y - h // 2
            elif e['align'] == 2: x -= w
            for q in parts: im.alpha_composite(q, (x, y)); x += q.width
            continue
        im.alpha_composite(p, (x, y))
    m = Image.new('L', (N * SS, N * SS), 0)
    ImageDraw.Draw(m).ellipse([0, 0, N * SS - 1, N * SS - 1], fill=255)
    return Image.composite(im, Image.new('RGBA', (N, N), BLACK + (255,)), m.resize((N, N), Image.LANCZOS))


def values(hour, minute, day, month, weekday, weather, temp, high, low, steps, heart, battery, second=0, sun=(17, 48), sleep='7h 32m'):
    return {SLEEP: sleep, SUN_H10: sun[0] // 10, SUN_H1: sun[0] % 10, SUN_M10: sun[1] // 10, SUN_M1: sun[1] % 10, HOUR_HAND: (hour % 12 + minute / 60) * 30, MINUTE_HAND: minute * 6, SECOND_HAND: second * 6, SWEEP_HAND: second * 6, S10: second // 10, S1: second % 10, H10: hour // 10, H1: hour % 10, M10: minute // 10, M1: minute % 10, D10: day // 10, D1: day % 10, MONTH: month, WEEKDAY: weekday,
            WEATHER_ICON: WEATHER.index(weather), TEMP: temp, HIGH: high, LOW: low, STEPS: steps, HEART: heart, BATTERY: battery, BATTERY_RATIO: battery}


# ---------- file format ----------
def varint(n):
    n &= (1 << 64) - 1
    out = b''
    while n > 127: out += bytes([n & 127 | 128]); n >>= 7
    return out + bytes([n])


def pb(items):
    out = b''
    for k, x in items:
        if isinstance(x, int): out += varint(k << 3) + varint(x)
        else:
            x = x.encode() if isinstance(x, str) else pb(x) if isinstance(x, list) else x
            out += varint(k << 3 | 2) + varint(len(x)) + x
    return out


name = lambda n: '%03d' % n
png = lambda n: 'A100_%03d.png' % n


def layer(i, e):
    names, at = [(1, name(n)) for n in e['names']], [(1, e['x']), (2, e['y'])]
    if e['kind'] == TEXT:
        body = (3, [(1, at + [(3, e['w']), (4, e['h'])]), (2, list(zip((1, 2, 3, 4), e['color'] + (255,)))), (3, e['sign']), (4, 1), (5, e['value']), (7, e['aod'])])
    elif e['kind'] == IMAGE: body = (4, names + [(2, at), (5, e['aod']), (6, 0)])
    elif e['kind'] == LIST: body = (5, names + [(2, at), (3, e['value']), (6, e['aod'])])
    elif e['kind'] == BAR: body = (9, names + [(2, at + [(3, e['w']), (4, e['h'])]), (3, e['value']), (6, e['aod']), (7, 0)])
    elif e['kind'] == HAND:
        r = e['h']
        body = (8, names + [(2, [(1, e['x'] - r), (2, e['y'] - r), (3, 2 * r), (4, 2 * r)]), (3, [(1, e['w']), (2, r)]), (4, 0), (5, 360), (6, e['value']), (9, e['aod'])])
    else: body = (6, names + [(2, ''), (3, at), (4, e['align']), (5, e['value']), (6, name(e['sign']) if e['sign'] else ''), (7, 0), (8, 0), (13, e['aod'])])
    return [(1, i), (2, e['kind']), body]


def layout(f):
    out = []
    for label, items in f.groups:
        if label == 3:
            out.append((1, [(1, 3), (2, 0)] + [(8, [(1, i), (2, 0), (5, list(zip((1, 2, 3, 4), box)))] + [(6, layer(j, e)) for j, e in enumerate(els)] + [(7, ''), (8, kind)])
                                               for i, (box, kind, els) in enumerate(items)]))
        else: out.append((1, [(1, label), (2, 0), (3, 0), (4, '')] + [(5, layer(i, e)) for i, e in enumerate(items)]))
    return pb(out + [(2, f.title), (3, f.title)])


def encode(im):
    raw = im.tobytes('raw', 'BGRA')
    px, out, i = struct.unpack('<%dI' % (len(raw) // 4), raw), [], 0
    # Fully transparent pixels are all the same, which keeps the runs long
    px = [p if p >> 24 else 0 for p in px]
    while i < len(px):
        j = i
        while j < len(px) and px[j] == px[i]: j += 1
        if j - i >= 4 or px[i] == 0x23456789: out += [0x23456789, px[i], j - i]
        else: out += px[i:j]
        i = j
    return struct.pack('<4H', 0x2345, 0x8888, im.width, im.height) + struct.pack('<%dI' % len(out), *out)


def binary(f):
    data, table = bytearray.fromhex('5555555501000001'), b''
    for im in f.images:
        blob = encode(im)
        table += struct.pack('<II', len(data), len(blob)); data += blob
    lay = layout(f)
    assert len(lay) < 65536
    return struct.pack('<HHIII', 2, len(lay), len(table), len(data), 0) + lay + table + bytes(data)


def xml(f):
    def line(i, e):
        a = {'index': i + 1}
        many, at = ','.join(png(n) for n in e['names']), '%d,%d' % (e['x'], e['y'])
        if e['kind'] == TEXT: a.update(draw_type='text', value_type=e['value'], ambient_mode=e['aod'], font_type=e['sign'], rect='%s,%d,%d' % (at, e['w'], e['h']))
        elif e['kind'] == IMAGE: a.update(draw_type='single_res', ambient_mode=e['aod'], res_name=many, res_position=at)
        elif e['kind'] == LIST: a.update(draw_type='selected_res', value_type=e['value'], ambient_mode=e['aod'], res_name=many, res_position=at)
        elif e['kind'] == BAR: a.update(draw_type='line_res', res_primary=many, res_secondary='', value_type=e['value'], ambient_mode=e['aod'], rect='%s,%d,%d' % (at, e['w'], e['h']), line_cap='square')
        elif e['kind'] == HAND: a.update(draw_type='hand_res', value_type=e['value'], ambient_mode=e['aod'], res_left=many, rotate_start_angel=0, rotate_end_angel=360,
                                         rotate_point_hand='%d,%d' % (e['w'], e['h']), rotate_rect='%d,%d,%d,%d' % (e['x'] - e['h'], e['y'] - e['h'], 2 * e['h'], 2 * e['h']))
        else: a.update(draw_type='combined_res', res_align=['left', 'center', 'right'][e['align']], value_type=e['value'], ambient_mode=e['aod'], res_name=many,
                       res_default='', res_sign=png(e['sign']) if e['sign'] else '', res_position=at)
        return '<layer ' + ' '.join('%s="%s"' % kv for kv in a.items()) + '/>'
    out = ['<?xml version="1.0" encoding="utf-8"?>', '<watchface>']
    for label, items in f.groups:
        if label == 3:
            out.append('    <element label="widget">')
            for i, (box, kind, els) in enumerate(items):
                out.append('        <container index="%d" data_type="%d" res_preview="" rect="%s" is_support_option="false">' % (i + 1, kind, ','.join(map(str, box))))
                out += ['            ' + line(j, e) for j, e in enumerate(els)] + ['        </container>']
        else:
            out.append('    <element label="%s" is_support_option="false" res_preview="">' % {0: 'background', 1: 'time', 2: 'date'}[label])
            out += ['        ' + line(i, e) for i, e in enumerate(items)]
        out.append('    </element>')
    return '\n'.join(out + ['</watchface>']).encode()


def package(f, cover, aod, path, version='2.1.2'):
    description = ('<?xml version="1.0" encoding="UTF-8"?>\n<HwTheme>\n<title>%s</title>\n<title-cn>%s</title-cn>\n<author>HuaSideload</author>\n<designer>HuaSideload</designer>\n'
                   '<screen>HWHD09</screen>\n<version>%s</version>\n<font>Default</font>\n<font-cn>默认</font-cn>\n<briefinfo></briefinfo>\n</HwTheme>\n' % (f.title, f.title, version)).encode()

    def store(files):
        b = io.BytesIO()
        with zipfile.ZipFile(b, 'w') as z:
            for n, x in files:
                info = zipfile.ZipInfo(n, (2026, 12, 24, 12, 0, 0)); info.compress_type = zipfile.ZIP_DEFLATED; info.external_attr = 0o644 << 16
                z.writestr(info, x)
        return b.getvalue()

    def picture(im, size, fmt):
        b = io.BytesIO(); im = im.resize((size, size), Image.LANCZOS)
        im.convert('RGB').save(b, fmt, quality=92); return b.getvalue()

    def as_png(im): b = io.BytesIO(); im.save(b, 'PNG'); return b.getvalue()
    inner = store([('watchface.bin', binary(f)), ('watchface/watch_face_config.xml', xml(f)), ('watchface/watch_face_info.xml', description)]
                  + [('watchface/res/' + png(i + 1), as_png(im)) for i, im in enumerate(f.images)])
    # Which kinds of data the face uses, same bit order as the exports of Theme Studio; the watch does not get this file
    bits = lambda on, groups: ','.join(''.join('1' if g * 32 + i in on else '0' for i in range(n)) for g, n in enumerate(groups))
    slot = lambda v: v + 19 if v < 51 else v + 13 if v < 70 else v + 12
    used = {e['value'] for _, g in f.groups for y in g for e in (y[2] if isinstance(y, tuple) else [y]) if e['value'] is not None}
    ability = ('<?xml version="1.0" encoding="UTF-8"?>\n<attribute>\n<dataType>%s</dataType>\n<valueType>%s</valueType>\n<xmlType>%s</xmlType>\n</attribute>' % (
        '00000000000111101010001001000000,00000000000000000000000000000000,00000000000000000000000', bits({slot(v) for v in used}, [32] * 18 + [23]),
        '00000010001101110000000000000000,00000000')).encode()
    sha = lambda b: hashlib.sha256(b).hexdigest().upper()
    codes = ','.join([sha(description), sha(inner), sha(ability), 'A75D19EA7A43F155C52B564310E34E463A05BC2CC110326121290C645829106D']).encode()
    open(path, 'wb').write(store([('description.xml', description), ('com.huawei.watchface', inner), ('ability.xml', ability), ('hashCode', codes),
                                  ('preview/cover.jpg', picture(cover, 960, 'JPEG')), ('preview/icon_small.jpg', picture(cover, 390, 'JPEG')), ('preview/aod.jpg', picture(aod, 960, 'JPEG'))]))
