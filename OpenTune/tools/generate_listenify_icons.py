#!/usr/bin/env python3
import json
import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "OpenTune", "Resources", "Assets.xcassets")
SIZE = 1024
SS = 4
PREVIEW = 256


def hex_rgb(value):
    value = value.lstrip("#")
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def linear_gradient(colors, angle_degrees, size=SIZE):
    angle = math.radians(angle_degrees)
    ys, xs = np.mgrid[0:size, 0:size].astype(np.float32) / (size - 1)
    t = (xs - 0.5) * math.cos(angle) + (ys - 0.5) * math.sin(angle)
    t = (t - t.min()) / (t.max() - t.min())
    stops = np.linspace(0, 1, len(colors))
    rgb = np.array([hex_rgb(c) for c in colors], dtype=np.float32)
    out = np.zeros((size, size, 3), dtype=np.float32)
    for channel in range(3):
        out[..., channel] = np.interp(t, stops, rgb[:, channel])
    return out


def radial_glow(base, color, center, radius, strength):
    size = base.shape[0]
    ys, xs = np.mgrid[0:size, 0:size].astype(np.float32) / (size - 1)
    d = np.sqrt((xs - center[0]) ** 2 + (ys - center[1]) ** 2) / radius
    w = np.clip(1 - d, 0, 1) ** 2 * strength
    rgb = np.array(hex_rgb(color), dtype=np.float32)
    return base * (1 - w[..., None]) + rgb * w[..., None]


def to_image(array):
    return Image.fromarray(np.clip(array, 0, 255).astype(np.uint8), "RGB")


def mark_shapes(scale=1.0):
    s = SS
    bar = 112 * scale
    gap = 44 * scale
    cx, cy = SIZE / 2, SIZE / 2
    total_w = bar * 3 + gap * 2 + 0
    left = cx - (total_w + bar * 0.15) / 2
    bottom = cy + 262 * scale
    heights = [524 * scale, 336 * scale, 214 * scale]
    shapes = []
    for index, height in enumerate(heights):
        x0 = left + index * (bar + gap)
        shapes.append(("bar", index, [x0 * s, (bottom - height) * s, (x0 + bar) * s, bottom * s], bar * s / 2))
    base_top = bottom - bar
    shapes.append(("base", 3, [left * s, base_top * s, (left + total_w) * s, bottom * s], bar * s / 2))
    dot_r = 60 * scale
    dot_cx = left + 2 * (bar + gap) + bar / 2
    dot_cy = bottom - heights[0] + dot_r
    shapes.append(("dot", 4, [(dot_cx - dot_r) * s, (dot_cy - dot_r) * s, (dot_cx + dot_r) * s, (dot_cy + dot_r) * s], 0))
    return shapes


def mark_mask(parts, scale=1.0):
    mask = Image.new("L", (SIZE * SS, SIZE * SS), 0)
    draw = ImageDraw.Draw(mask)
    for kind, index, box, radius in mark_shapes(scale):
        if index not in parts:
            continue
        if kind == "dot":
            draw.ellipse(box, fill=255)
        else:
            draw.rounded_rectangle(box, radius=radius, fill=255)
    return mask.resize((SIZE, SIZE), Image.LANCZOS)


ALL = {0, 1, 2, 3}
DOT = {4}


def fill_layer(color_spec):
    if isinstance(color_spec, str):
        return Image.new("RGB", (SIZE, SIZE), hex_rgb(color_spec))
    colors, angle = color_spec
    return to_image(linear_gradient(colors, angle))


def compose(variant, transparent=False, tinted=False):
    if transparent:
        canvas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    else:
        bg = linear_gradient(variant["bg"], variant.get("angle", 90))
        for glow in variant.get("glows", []):
            bg = radial_glow(bg, *glow)
        canvas = to_image(bg).convert("RGBA")
        extra = variant.get("extra")
        if extra:
            extra(canvas, variant)

    body = mark_mask(ALL)
    dot = mark_mask(DOT)
    if tinted:
        white = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 255))
        canvas.paste(white, (0, 0), body)
        canvas.paste(Image.new("RGBA", (SIZE, SIZE), (200, 200, 200, 255)), (0, 0), dot)
        return canvas

    if variant.get("shadow") and not transparent:
        shadow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
        offset = mark_mask(ALL | DOT).filter(ImageFilter.GaussianBlur(28))
        shadow.paste(Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, variant["shadow"])), (0, 18), offset)
        canvas = Image.alpha_composite(canvas, shadow)

    bars = variant.get("bars")
    if bars:
        for index, color in enumerate(bars):
            canvas.paste(fill_layer(color).convert("RGBA"), (0, 0), mark_mask({index}))
        canvas.paste(fill_layer(variant["mark"]).convert("RGBA"), (0, 0), mark_mask({3}))
    else:
        canvas.paste(fill_layer(variant["mark"]).convert("RGBA"), (0, 0), body)
    canvas.paste(fill_layer(variant["dot"]).convert("RGBA"), (0, 0), dot)

    edge = variant.get("edge")
    if edge and not transparent:
        outline = mark_mask(ALL | DOT).filter(ImageFilter.FIND_EDGES).filter(ImageFilter.GaussianBlur(1.2))
        canvas.paste(Image.new("RGBA", (SIZE, SIZE), hex_rgb(edge) + (255,)), (0, 0), outline.point(lambda v: min(255, v * 2)))
    return canvas


def neon_glow(canvas, variant):
    glow = mark_mask(ALL | DOT).filter(ImageFilter.GaussianBlur(38))
    layer = Image.new("RGBA", (SIZE, SIZE), hex_rgb(variant["glow"]) + (255,))
    canvas.paste(layer, (0, 0), glow.point(lambda v: min(255, int(v * 1.6))))


def sun_rings(canvas, variant):
    draw = ImageDraw.Draw(canvas)
    for index, radius in enumerate([600, 470, 350]):
        alpha = 26 + index * 10
        draw.ellipse([512 - radius, 900 - radius, 512 + radius, 900 + radius], outline=(255, 255, 255, alpha), width=10)


def grain_dots(canvas, variant):
    rng = np.random.default_rng(7)
    draw = ImageDraw.Draw(canvas)
    for _ in range(900):
        x, y = rng.integers(0, SIZE, 2)
        a = int(rng.integers(8, 26))
        draw.point((int(x), int(y)), fill=(255, 255, 255, a))


def studio_ticks(canvas, variant):
    draw = ImageDraw.Draw(canvas)
    for index in range(17):
        y = 168 + index * 43
        alpha = 22 if index % 4 else 40
        draw.rounded_rectangle([132, y, 892, y + 4], radius=2, fill=(255, 255, 255, alpha))


def frost_panel(canvas, variant):
    panel = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(panel)
    draw.rounded_rectangle([170, 170, 854, 854], radius=150, fill=(255, 255, 255, 120), outline=(255, 255, 255, 200), width=4)
    panel = panel.filter(ImageFilter.GaussianBlur(2))
    canvas.alpha_composite(panel)


VARIANTS = [
    ("Original", "AppIcon", "Listenify Original", {
        "bg": ["#140F3D", "#3B1FD1", "#7B3BFF"], "angle": 60, "glows": [("#FF7A59", (0.85, 0.15), 0.6, 0.35)],
        "mark": "#FFFFFF", "dot": "#FFB24D", "shadow": 70, "dark_mark": "#FFFFFF", "dark_dot": "#FFB24D"}),
    ("Midnight", "AppIcon-Listenify-Midnight", "Midnight", {
        "bg": ["#03040B", "#0D1230", "#18204D"], "angle": 75, "mark": (["#E9EDFF", "#9EAAD9"], 90), "dot": "#6F8BFF", "shadow": 90}),
    ("Glacier", "AppIcon-Listenify-Glacier", "Glacier", {
        "bg": ["#EAF7FF", "#B7E3FA", "#7FC4EB"], "angle": 70, "mark": "#0E3456", "dot": "#2AA7E8", "shadow": 30}),
    ("Carbon", "AppIcon-Listenify-Carbon", "Carbon", {
        "bg": ["#1B1C1F", "#34363B", "#202124"], "angle": 45, "mark": (["#F2F3F5", "#9A9DA4"], 90), "dot": "#C9CCD2", "shadow": 80}),
    ("Crimson", "AppIcon-Listenify-Crimson", "Crimson", {
        "bg": ["#3A0610", "#8E0F24", "#C21E3A"], "angle": 60, "mark": "#FFFFFF", "dot": "#FFC2CC", "shadow": 70}),
    ("Electric", "AppIcon-Listenify-Electric", "Electric", {
        "bg": ["#0035C9", "#0A6CFF", "#2BB0FF"], "angle": 60, "mark": "#FFFFFF", "dot": "#7DF9FF", "shadow": 60}),
    ("Violet", "AppIcon-Listenify-Violet", "Violet", {
        "bg": ["#250A4A", "#5A1BA8", "#8D3FE0"], "angle": 60, "mark": "#FFFFFF", "dot": "#F0B8FF", "shadow": 70}),
    ("Emerald", "AppIcon-Listenify-Emerald", "Emerald", {
        "bg": ["#03241A", "#0B5E43", "#17946A"], "angle": 60, "mark": "#FFFFFF", "dot": "#9BF5C9", "shadow": 70}),
    ("Solar", "AppIcon-Listenify-Solar", "Solar", {
        "bg": ["#FF5E1A", "#FF8A1F", "#FFC23D"], "angle": 60, "mark": "#FFFFFF", "dot": "#5A1A00", "shadow": 50}),
    ("Mono", "AppIcon-Listenify-Mono", "Mono", {
        "bg": ["#000000", "#000000"], "mark": "#FFFFFF", "dot": "#FFFFFF"}),
    ("Frost", "AppIcon-Listenify-Frost", "Frost", {
        "bg": ["#F7F9FC", "#DDE5EF", "#C9D6E6"], "angle": 60, "mark": "#3A4A63", "dot": "#7FA2D6", "extra": frost_panel, "shadow": 25}),
    ("Spectrum", "AppIcon-Listenify-Spectrum", "Spectrum", {
        "bg": ["#0B0B12", "#15151F"], "angle": 90, "mark": "#FFFFFF", "dot": "#FFD43B",
        "bars": ["#FF4D6D", "#7C5CFF", "#22C3EE"]}),
    ("Obsidian", "AppIcon-Listenify-Obsidian", "Obsidian", {
        "bg": ["#050506", "#101013", "#050506"], "angle": 45, "mark": (["#2A2A30", "#141417"], 90), "dot": "#2E2E35",
        "edge": "#5C5C66"}),
    ("Pearl", "AppIcon-Listenify-Pearl", "Pearl", {
        "bg": ["#FFFDF8", "#F3EEE5", "#E7E0D4"], "angle": 60, "mark": "#2F2B27", "dot": "#C7A97A", "shadow": 22}),
    ("Aurora", "AppIcon-Listenify-Aurora", "Aurora", {
        "bg": ["#041B2B", "#0B3B4F", "#1A1446"], "angle": 80,
        "glows": [("#2EF2B5", (0.2, 0.25), 0.7, 0.55), ("#8B5CFF", (0.85, 0.85), 0.7, 0.55)],
        "mark": "#FFFFFF", "dot": "#9CFFE0", "shadow": 60}),
    ("Studio", "AppIcon-Listenify-Studio", "Studio", {
        "bg": ["#18191C", "#232428"], "angle": 90, "mark": "#F4F4F4", "dot": "#FF3B30", "extra": studio_ticks, "shadow": 60}),

    ("Dusk", "AppIcon-Listenify-Dusk", "Dusk", {
        "bg": ["#1B1036", "#6B2C70", "#F26B5B"], "angle": 90, "mark": "#FFFFFF", "dot": "#FFD27A", "shadow": 60}),
    ("Lagoon", "AppIcon-Listenify-Lagoon", "Lagoon", {
        "bg": ["#00353F", "#00806E", "#3FD6B8"], "angle": 60, "mark": "#FFFFFF", "dot": "#B8FFF0", "shadow": 60}),
    ("Rose", "AppIcon-Listenify-Rose", "Rosé", {
        "bg": ["#FFE3E8", "#FFB8C6", "#F48BA3"], "angle": 60, "mark": "#5E1A2E", "dot": "#FFFFFF", "shadow": 25}),
    ("Lime", "AppIcon-Listenify-Lime", "Lime", {
        "bg": ["#C6F432", "#8EDB1F"], "angle": 60, "mark": "#0F2A06", "dot": "#FFFFFF", "shadow": 25}),
    ("Gilded", "AppIcon-Listenify-Gilded", "Gilded", {
        "bg": ["#0C0B09", "#1D1A14"], "angle": 60, "mark": (["#FFE7A3", "#C9962E", "#8A5F12"], 90), "dot": "#FFE7A3", "shadow": 80}),
    ("Pulse", "AppIcon-Listenify-Pulse", "Pulse", {
        "bg": ["#06030F", "#120726"], "angle": 90, "mark": "#FFFFFF", "dot": "#FF4FD8", "glow": "#9B5CFF", "extra": neon_glow}),
    ("Sakura", "AppIcon-Listenify-Sakura", "Sakura", {
        "bg": ["#FF9EC0", "#FF6F9F", "#E0457E"], "angle": 60, "mark": "#FFFFFF", "dot": "#FFE6F0", "shadow": 45}),
    ("Ember", "AppIcon-Listenify-Ember", "Ember", {
        "bg": ["#1A0500", "#5A1300", "#C23A00"], "angle": 80, "glows": [("#FF7A1A", (0.5, 1.0), 0.7, 0.55)],
        "mark": "#FFFFFF", "dot": "#FFB347", "shadow": 70}),
    ("Mint", "AppIcon-Listenify-Mint", "Mint", {
        "bg": ["#E9FFF6", "#B9F5DD", "#7EE6C0"], "angle": 60, "mark": "#0B4733", "dot": "#20C997", "shadow": 22}),
    ("Indigo", "AppIcon-Listenify-Indigo", "Indigo", {
        "bg": ["#0E0B3A", "#2B2391", "#4B3FD9"], "angle": 60, "mark": "#FFFFFF", "dot": "#A9B4FF", "shadow": 70}),
    ("Coral", "AppIcon-Listenify-Coral", "Coral", {
        "bg": ["#FF8A66", "#FF5E62"], "angle": 60, "mark": "#FFFFFF", "dot": "#FFE1D2", "shadow": 45}),
    ("Sapphire", "AppIcon-Listenify-Sapphire", "Sapphire", {
        "bg": ["#020B2B", "#08307A", "#0F5BD6"], "angle": 70, "glows": [("#4FC3FF", (0.8, 0.15), 0.6, 0.35)],
        "mark": (["#FFFFFF", "#CFE4FF"], 90), "dot": "#7FD3FF", "shadow": 80}),
    ("Lavender", "AppIcon-Listenify-Lavender", "Lavender", {
        "bg": ["#F3EDFF", "#DCCBFF", "#BFA6FF"], "angle": 60, "mark": "#3A2275", "dot": "#8E6BFF", "shadow": 22}),
    ("Copper", "AppIcon-Listenify-Copper", "Copper", {
        "bg": ["#1E1410", "#2E1F18"], "angle": 60, "mark": (["#FFC9A3", "#C8743F", "#8A4521"], 90), "dot": "#FFC9A3", "shadow": 80}),
    ("Sky", "AppIcon-Listenify-Sky", "Sky", {
        "bg": ["#6CC8FF", "#3FA2F7", "#2F7CF0"], "angle": 90, "mark": "#FFFFFF", "dot": "#FFF5B8", "extra": sun_rings, "shadow": 40}),
    ("Plum", "AppIcon-Listenify-Plum", "Plum", {
        "bg": ["#1F0718", "#4D0F3C", "#7E1D5F"], "angle": 60, "mark": "#FFFFFF", "dot": "#FF9BD5", "shadow": 70}),
    ("Dune", "AppIcon-Listenify-Dune", "Dune", {
        "bg": ["#F5E2C2", "#E4C08E", "#C99A5E"], "angle": 80, "mark": "#3B2410", "dot": "#FFF4DE", "extra": grain_dots, "shadow": 25}),
    ("Ruby", "AppIcon-Listenify-Ruby", "Ruby", {
        "bg": ["#12000A", "#3D0018"], "angle": 60, "mark": (["#FF6B8B", "#C3002F"], 90), "dot": "#FF9FB3", "edge": "#FF4D6D", "shadow": 80}),
    ("Slate", "AppIcon-Listenify-Slate", "Slate", {
        "bg": ["#2B3440", "#3E4A59", "#566375"], "angle": 60, "mark": "#F2F5F8", "dot": "#9FB3C8", "shadow": 60}),
    ("Holo", "AppIcon-Listenify-Holo", "Holo", {
        "bg": ["#0D0D14", "#191926"], "angle": 90, "mark": (["#7CF7FF", "#B48CFF", "#FF8AD8", "#FFD97A"], 135), "dot": "#FFFFFF", "shadow": 70}),
    ("Vapor", "AppIcon-Listenify-Vapor", "Vapor", {
        "bg": ["#2A0A4A", "#7A1FA2", "#FF6AD5"], "angle": 90, "mark": "#FFFFFF", "dot": "#7DF9FF",
        "bars": ["#7DF9FF", "#FFFFFF", "#FFC6F2"], "shadow": 60}),
    ("Graphite Gold", "AppIcon-Listenify-GraphiteGold", "Graphite Gold", {
        "bg": ["#202124", "#2C2D31"], "angle": 45, "mark": "#ECECEC", "dot": "#E6B54A", "edge": "#6A6B70", "shadow": 70}),
]


def write_appiconset(asset, base, dark, tinted):
    folder = os.path.join(ASSETS, f"{asset}.appiconset")
    os.makedirs(folder, exist_ok=True)
    for name in os.listdir(folder):
        if name.endswith(".png"):
            os.remove(os.path.join(folder, name))
    base.convert("RGB").save(os.path.join(folder, f"{asset}-1024.png"), optimize=True)
    dark.save(os.path.join(folder, f"{asset}-Dark-1024.png"), optimize=True)
    tinted.save(os.path.join(folder, f"{asset}-Tinted-1024.png"), optimize=True)
    images = [
        {"filename": f"{asset}-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"},
        {"appearances": [{"appearance": "luminosity", "value": "dark"}], "filename": f"{asset}-Dark-1024.png",
         "idiom": "universal", "platform": "ios", "size": "1024x1024"},
        {"appearances": [{"appearance": "luminosity", "value": "tinted"}], "filename": f"{asset}-Tinted-1024.png",
         "idiom": "universal", "platform": "ios", "size": "1024x1024"},
    ]
    with open(os.path.join(folder, "Contents.json"), "w") as handle:
        json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, handle, indent=2)


def write_preview(name, image):
    folder = os.path.join(ASSETS, f"IconPreview-{name}.imageset")
    os.makedirs(folder, exist_ok=True)
    image.convert("RGB").resize((PREVIEW, PREVIEW), Image.LANCZOS).save(os.path.join(folder, f"IconPreview-{name}.png"), optimize=True)
    with open(os.path.join(folder, "Contents.json"), "w") as handle:
        json.dump({"images": [{"filename": f"IconPreview-{name}.png", "idiom": "universal"}],
                   "info": {"author": "xcode", "version": 1}}, handle, indent=2)


def write_brand_mark():
    folder = os.path.join(ASSETS, "ListenifyMark.imageset")
    os.makedirs(folder, exist_ok=True)
    mark = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    mark.paste(Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 255)), (0, 0), mark_mask(ALL | DOT))
    mark = mark.crop(mark.getbbox()).resize((512, 512), Image.LANCZOS)
    mark.save(os.path.join(folder, "ListenifyMark.png"), optimize=True)
    with open(os.path.join(folder, "Contents.json"), "w") as handle:
        json.dump({"images": [{"filename": "ListenifyMark.png", "idiom": "universal"}],
                   "info": {"author": "xcode", "version": 1},
                   "properties": {"template-rendering-intent": "template"}}, handle, indent=2)


def main():
    for _, asset, _, variant in VARIANTS:
        base = compose(variant)
        dark_variant = dict(variant)
        dark_variant["mark"] = variant.get("dark_mark", variant["mark"] if variant.get("bars") or asset.endswith("Spectrum") else "#FFFFFF")
        dark_variant["dot"] = variant.get("dark_dot", variant["dot"] if variant["dot"] not in ("#5A1A00", "#2E2E35") else "#FFFFFF")
        dark = compose(dark_variant, transparent=True)
        tinted = compose(variant, transparent=True, tinted=True)
        write_appiconset(asset, base, dark, tinted)
        write_preview(asset, base)
    for folder in sorted(os.listdir(ASSETS)):
        if not folder.endswith(".appiconset") or "Listenify" in folder or folder == "AppIcon.appiconset":
            continue
        name = folder[: -len(".appiconset")]
        source = next((f for f in os.listdir(os.path.join(ASSETS, folder)) if f.endswith(".png")), None)
        if source:
            write_preview(name, Image.open(os.path.join(ASSETS, folder, source)))
    write_brand_mark()


if __name__ == "__main__":
    main()
