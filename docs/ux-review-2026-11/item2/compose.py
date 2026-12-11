#!/usr/bin/env python3
"""UX review 2026-11, item 2: builds layout.png (two captures stacked) and corners.png
(the four boxes plus a zoomed corner of each), removes the intermediate captures and
quantises every PNG here to 256 colours. Run after capture.mjs:

    python3 -I docs/ux-review-2026-11/item2/compose.py
"""
import json
import os
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
S = 2  # deviceScaleFactor


def p(name):
    return os.path.join(HERE, name)


def font(size):
    for path in ('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
                 '/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf'):
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def stack(out, parts, gap=24 * S):
    ims = [Image.open(p(x)).convert('RGB') for x in parts]
    w = max(i.width for i in ims)
    h = sum(i.height for i in ims) + gap * (len(ims) - 1)
    canvas = Image.new('RGB', (w, h), 'white')
    y = 0
    for i, im in enumerate(ims):
        canvas.paste(im, (0, y))
        y += im.height
        if i < len(ims) - 1:
            ImageDraw.Draw(canvas).line([(16 * S, y + gap // 2), (w - 16 * S, y + gap // 2)], fill='#ced4da', width=S)
            y += gap
    canvas.save(p(out))


def corners():
    raw = Image.open(p('corners-raw.png')).convert('RGB')
    rects = json.load(open(p('.corners-rects.json')))
    labels = ['(a) core 3px', '(b) 6px, gray-3', '(c) 6px, schaduw', 'Mijn pagina']
    side = 30  # css px around the top-left corner
    tile = 240  # px: 4x the device pixels, 8x css
    row_h = tile + 40 * S
    canvas = Image.new('RGB', (raw.width, raw.height + row_h), 'white')
    canvas.paste(raw, (0, 0))
    d = ImageDraw.Draw(canvas)
    d.text((16 * S, raw.height + 4 * S), 'Linkerbovenhoek vergroot (8x):', fill='#212529', font=font(13 * S))
    for i, r in enumerate(rects):
        x0, y0 = int((r['x'] - 8) * S), int((r['y'] - 8) * S)
        crop = raw.crop((x0, y0, x0 + side * S, y0 + side * S)).resize((tile, tile), Image.NEAREST)
        cx = int(r['x'] * S)
        cy = raw.height + 24 * S
        canvas.paste(crop, (cx, cy))
        d.rectangle([cx, cy, cx + tile - 1, cy + tile - 1], outline='#adb5bd', width=1)
        d.text((cx + tile + 8 * S, cy), labels[i], fill='#495057', font=font(12 * S))
    canvas.save(p('corners.png'))


def quantise():
    for f in sorted(os.listdir(HERE)):
        if f.endswith('.png'):
            im = Image.open(p(f)).convert('RGB')
            im.quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).save(p(f), optimize=True)


if os.path.exists(p('layout-a.png')):
    stack('layout.png', ['layout-a.png', 'layout-b.png'])
if os.path.exists(p('corners-raw.png')):
    corners()
for f in ('layout-a.png', 'layout-b.png', 'corners-raw.png', '.corners-rects.json'):
    if os.path.exists(p(f)):
        os.remove(p(f))
quantise()
for f in sorted(os.listdir(HERE)):
    if f.endswith('.png'):
        print(f, Image.open(p(f)).size, os.path.getsize(p(f)) // 1024, 'KB')
