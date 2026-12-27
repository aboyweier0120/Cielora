"""把 BrandMark 的矢量标渲染成四端应用图标。

设计口径（与 lib/ui/widgets/brand_mark.dart 保持一致）：
外圈主描边 + 内圈 30% 弱描边 + 五根等差圆头音波条。

产出：
  assets/icon/app_icon_1024.png            满版浅玻璃底（iOS / Android legacy）
  assets/icon/app_icon_squircle_1024.png   圆角方 + 透明留边（macOS / Windows）
  assets/icon/app_icon_mark_1024.png       纯标（Android 自适应前景）
  lib/assets/logo_app.png                  应用内 512
  windows/runner/resources/app_icon.ico
  ios / macos / android 各尺寸

运行：python tool/render_icon.py
"""

from __future__ import annotations

import os
import struct
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SS = 4  # 超采样倍数
INK = (11, 11, 13)

# 图标内的标占画布比例
MARK_RATIO = 0.58
SQUIRCLE_RADIUS = 0.2237
SQUIRCLE_MARGIN = 0.085


def _rr(draw, box, radius, **kw):
    draw.rounded_rectangle(box, radius=radius, **kw)


def draw_mark(
    img: Image.Image, cx: float, cy: float, diameter: float, simplified: bool = False
) -> None:
    """在 img 上以 (cx, cy) 为中心画标，diameter 为标的外径。

    simplified=True 用于 24px 以内的小图标：去掉底盘和内圈、加粗描边与音波条，
    否则缩到 16px 会糊成一个黑点。
    """
    d = diameter
    r = d / 2
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    dr = ImageDraw.Draw(layer)

    if not simplified:
        # 底盘：几乎不可见的墨色填充，只用来在纯白上托住描边
        dr.ellipse(
            [
                cx - (r - d * .02),
                cy - (r - d * .02),
                cx + (r - d * .02),
                cy + (r - d * .02),
            ],
            fill=INK + (9,),
        )

    # 外圈 + 竖条统一用纯墨色，边缘干净、缩到 16px 也不糊
    solid = Image.new("RGBA", img.size, (0, 0, 0, 0))
    gd = ImageDraw.Draw(solid)

    mask = Image.new("L", img.size, 0)
    md = ImageDraw.Draw(mask)
    ring_w = d * (.055 if simplified else .045)
    rr = r - d * .058
    md.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], outline=255, width=int(ring_w))

    bar_w = d * (.085 if simplified else .070)
    gap = d * (.050 if simplified else .050)
    factors = [.34, .58, .86, .58, .34]
    total = len(factors) * bar_w + (len(factors) - 1) * gap
    max_h = r * .76
    left = cx - total / 2
    for f in factors:
        h = max_h * f
        md.rounded_rectangle(
            [left, cy - h / 2, left + bar_w, cy + h / 2],
            radius=bar_w / 2,
            fill=255,
        )
        left += bar_w + gap

    clipped = Image.new("RGBA", img.size, INK + (242,))
    clipped.putalpha(mask.point(lambda v: 242 if v else 0))
    layer = Image.alpha_composite(layer, clipped)

    if not simplified:
        # 内圈：弱化的第二层，制造玻璃感
        ir = d * .30
        ImageDraw.Draw(layer).ellipse(
            [cx - ir, cy - ir, cx + ir, cy + ir],
            outline=INK + (78,),
            width=int(d * .028),
        )

    img.alpha_composite(layer)


def backdrop(size: int) -> Image.Image:
    """浅瓷白玻璃底：斜向渐变 + 左上柔光，保持通透不发灰。"""
    img = Image.new("RGBA", (size, size), (255, 255, 255, 255))
    dr = ImageDraw.Draw(img)
    for y in range(size):
        t = y / max(size - 1, 1)
        v = int(255 - 16 * t)
        dr.line([(0, y), (size, y)], fill=(v, v, min(255, v + 4), 255))

    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse(
        [-size * .35, -size * .45, size * .78, size * .62],
        fill=(255, 255, 255, 170),
    )
    glow = glow.filter(ImageFilter.GaussianBlur(size * .10))
    img.alpha_composite(glow)
    return img


def build_flat(size: int = 1024, simplified: bool = False) -> Image.Image:
    """满版方图：iOS、Android legacy 用。"""
    s = size * SS
    img = backdrop(s)
    draw_mark(img, s / 2, s / 2, s * (MARK_RATIO + .10 if simplified else MARK_RATIO), simplified)
    # 极细内描边，白底上也能看出边缘
    ImageDraw.Draw(img).rounded_rectangle(
        [s * .004, s * .004, s * .996, s * .996],
        radius=s * .02,
        outline=(0, 0, 0, 16),
        width=max(2, int(s * .0022)),
    )
    return img.resize((size, size), Image.LANCZOS)


def build_squircle(size: int = 1024, simplified: bool = False) -> Image.Image:
    """圆角方 + 透明留边：macOS、Windows 用。"""
    s = size * SS
    tile = build_flat(size * SS, simplified=simplified)
    mask = Image.new("L", (s, s), 0)
    m = s * SQUIRCLE_MARGIN
    ImageDraw.Draw(mask).rounded_rectangle(
        [m, m, s - m, s - m],
        radius=(s - 2 * m) * SQUIRCLE_RADIUS,
        fill=255,
    )
    out = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    out.paste(tile, (0, 0), mask)
    return out.resize((size, size), Image.LANCZOS)


def build_circle(size: int = 1024) -> Image.Image:
    """圆形裁切：Android ic_launcher_round 用。"""
    s = size * SS
    tile = build_flat(size * SS)
    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).ellipse([0, 0, s, s], fill=255)
    out = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    out.paste(tile, (0, 0), mask)
    return out.resize((size, size), Image.LANCZOS)


def build_mark(size: int = 1024, ratio: float = .60) -> Image.Image:
    """纯标透明底：Android 自适应前景 / monochrome 用。"""
    s = size * SS
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    draw_mark(img, s / 2, s / 2, s * ratio)
    return img.resize((size, size), Image.LANCZOS)


def save_ico(path: str, master: Image.Image, sizes=(16, 24, 32, 48, 64, 128, 256)) -> None:
    frames = []
    for sz in sizes:
        # 小尺寸单独重画简化版，直接从 1024 硬缩会糊成一团
        f = build_squircle(sz, simplified=True) if sz <= 24 else master.resize(
            (sz, sz), Image.LANCZOS
        )
        import io

        buf = io.BytesIO()
        f.save(buf, format="PNG")
        frames.append((sz, buf.getvalue()))

    count = len(frames)
    header = struct.pack("<HHH", 0, 1, count)
    offset = 6 + 16 * count
    entries, blobs = b"", b""
    for sz, data in frames:
        w = 0 if sz >= 256 else sz
        entries += struct.pack("<BBBBHHII", w, w, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
        blobs += data
    with open(path, "wb") as fh:
        fh.write(header + entries + blobs)


def main() -> None:
    icon_dir = os.path.join(ROOT, "assets", "icon")
    os.makedirs(icon_dir, exist_ok=True)

    flat = build_flat(1024)
    squircle = build_squircle(1024)
    mark = build_mark(1024)

    flat.save(os.path.join(icon_dir, "app_icon_1024.png"))
    squircle.save(os.path.join(icon_dir, "app_icon_squircle_1024.png"))
    mark.save(os.path.join(icon_dir, "app_icon_mark_1024.png"))
    squircle.resize((512, 512), Image.LANCZOS).save(
        os.path.join(ROOT, "lib", "assets", "logo_app.png")
    )

    # iOS：满版，不允许透明
    ios_dir = os.path.join(ROOT, "ios", "Runner", "Assets.xcassets", "AppIcon.appiconset")
    ios = {
        "Icon-App-20x20@1x.png": 20,
        "Icon-App-20x20@2x.png": 40,
        "Icon-App-20x20@3x.png": 60,
        "Icon-App-29x29@1x.png": 29,
        "Icon-App-29x29@2x.png": 58,
        "Icon-App-29x29@3x.png": 87,
        "Icon-App-40x40@1x.png": 40,
        "Icon-App-40x40@2x.png": 80,
        "Icon-App-40x40@3x.png": 120,
        "Icon-App-60x60@2x.png": 120,
        "Icon-App-60x60@3x.png": 180,
        "Icon-App-76x76@1x.png": 76,
        "Icon-App-76x76@2x.png": 152,
        "Icon-App-83.5x83.5@2x.png": 167,
        "Icon-App-1024x1024@1x.png": 1024,
    }
    for name, sz in ios.items():
        tile = build_flat(sz, simplified=True) if sz <= 24 else flat.resize(
            (sz, sz), Image.LANCZOS
        )
        tile.convert("RGB").save(os.path.join(ios_dir, name))

    # macOS：圆角方 + 透明留边
    mac_dir = os.path.join(ROOT, "macos", "Runner", "Assets.xcassets", "AppIcon.appiconset")
    for sz in (16, 32, 64, 128, 256, 512, 1024):
        squircle.resize((sz, sz), Image.LANCZOS).save(
            os.path.join(mac_dir, f"app_icon_{sz}.png")
        )

    # Windows
    save_ico(os.path.join(ROOT, "windows", "runner", "resources", "app_icon.ico"), squircle)

    # Android
    res = os.path.join(ROOT, "android", "app", "src", "main", "res")
    dens = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    for folder, sz in dens.items():
        flat.resize((sz, sz), Image.LANCZOS).save(os.path.join(res, folder, "ic_launcher.png"))
        build_circle(sz).save(os.path.join(res, folder, "ic_launcher_round.png"))
        # 自适应前景：108dp 画布，标占 60%
        fg = int(sz * 108 / 48)
        build_mark(fg, .60).save(os.path.join(res, folder, "ic_launcher_foreground.png"))

    print("icon: ok")


if __name__ == "__main__":
    main()
