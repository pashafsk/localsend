"""Builds store-style screenshots: headline on Offgrid green + the real app screenshot below.

Usage: python3 caption_screenshots.py <raw_dir> <out_dir>
Output keeps each device's exact pixel size, so the files upload as-is.
"""
import math
import os
import sys

import cairocffi as cairo

RAW, OUT = sys.argv[1], sys.argv[2]

CAPTIONS = {
    '01_chats': ('Chat without internet', 'No SIM, no data plan, no account'),
    '02_chat': ('Photos and read receipts', 'Straight to the phone next to you'),
    '03_group': ('Groups for family, camp & crew', 'Everyone on the same Wi-Fi or hotspot'),
    '04_verify': ('End-to-end encrypted', 'Verify each other in person'),
    '05_start_network': ('No Wi-Fi? No problem', 'Turn any phone into the network'),
    '06_profile': ('Your name, your photo', 'No phone number needed'),
}

# Which device folders get which output folder name.
TARGETS = {
    'ios_6.9in_1320x2868': 'app-store/iphone-6.9in',
    'ios_ipad_13in_2064x2752': 'app-store/ipad-13in',
    'android_phone_1080x2400': 'google-play/phone',
    'android_tablet_1600x2560': 'google-play/tablet-10in',
}

DARK = (0 / 255, 110 / 255, 90 / 255)
GREEN = (0 / 255, 168 / 255, 132 / 255)


def rounded_rect(ctx, x, y, w, h, r):
    ctx.new_sub_path()
    ctx.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    ctx.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    ctx.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    ctx.arc(x + r, y + r, r, math.pi, 1.5 * math.pi)
    ctx.close_path()


def fit_font(ctx, text, max_w, size, weight):
    ctx.select_font_face('Inter', cairo.FONT_SLANT_NORMAL, weight)
    while size > 10:
        ctx.set_font_size(size)
        if ctx.text_extents(text)[4] <= max_w:
            return size
        size -= 2
    return size


def centered(ctx, text, cx, y):
    ext = ctx.text_extents(text)
    ctx.move_to(cx - ext[4] / 2 - ext[0], y)
    ctx.show_text(text)


def build(raw_path, out_path, title, subtitle):
    shot = cairo.ImageSurface.create_from_png(raw_path)
    W, H = shot.get_width(), shot.get_height()
    landscape_ish = W / H > 0.6  # tablets

    surf = cairo.ImageSurface(cairo.FORMAT_RGB24, W, H)
    ctx = cairo.Context(surf)
    grad = cairo.LinearGradient(0, 0, W, H)
    grad.add_color_stop_rgb(0, *DARK)
    grad.add_color_stop_rgb(1, *GREEN)
    ctx.set_source(grad)
    ctx.paint()

    # Headline area
    top = H * 0.045
    title_size = fit_font(ctx, title, W * 0.88, int(W * (0.055 if landscape_ish else 0.078)), cairo.FONT_WEIGHT_BOLD)
    ctx.set_source_rgb(1, 1, 1)
    ctx.select_font_face('Inter', cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD)
    ctx.set_font_size(title_size)
    centered(ctx, title, W / 2, top + title_size)
    sub_size = fit_font(ctx, subtitle, W * 0.88, int(title_size * 0.58), cairo.FONT_WEIGHT_NORMAL)
    ctx.select_font_face('Inter', cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_NORMAL)
    ctx.set_font_size(sub_size)
    ctx.set_source_rgba(1, 1, 1, 0.88)
    centered(ctx, subtitle, W / 2, top + title_size * 1.25 + sub_size * 1.1)
    header_h = top + title_size * 1.25 + sub_size * 1.1 + H * 0.035

    # Screenshot, scaled to fit below the headline, with rounded corners and a soft shadow
    avail_h = H - header_h - H * 0.03
    scale = min((W * 0.84) / W, avail_h / H)
    sw, sh = W * scale, H * scale
    x = (W - sw) / 2
    y = header_h
    radius = sw * 0.06

    for i in range(18, 0, -2):
        ctx.set_source_rgba(0, 0, 0, 0.018)
        rounded_rect(ctx, x - i * 0.6, y - i * 0.2 + i * 0.8, sw + i * 1.2, sh + i * 1.2, radius + i)
        ctx.fill()

    ctx.save()
    rounded_rect(ctx, x, y, sw, sh, radius)
    ctx.clip()
    ctx.translate(x, y)
    ctx.scale(scale, scale)
    ctx.set_source_surface(shot, 0, 0)
    ctx.get_source().set_filter(cairo.FILTER_BEST)
    ctx.paint()
    ctx.restore()

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    surf.write_to_png(out_path)


for device, folder in TARGETS.items():
    src_dir = os.path.join(RAW, device)
    if not os.path.isdir(src_dir):
        continue
    for name, (title, subtitle) in CAPTIONS.items():
        src = os.path.join(src_dir, f'{name}.png')
        if os.path.exists(src):
            build(src, os.path.join(OUT, folder, f'{name}.png'), title, subtitle)
            print('built', folder, name)
