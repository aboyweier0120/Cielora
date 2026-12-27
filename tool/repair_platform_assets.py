"""重建被 LFS 指针占位过的平台图片资源（web 图标、Android 通知图标等）。

素材来自 tool/render_icon.py 生成的 assets/icon/*.png，不依赖任何外部下载。
用法：先 `python tool/render_icon.py`，再 `python tool/repair_platform_assets.py`
"""

import os

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ICON_DIR = os.path.join(ROOT, "assets", "icon")


def load(name: str) -> Image.Image:
    return Image.open(os.path.join(ICON_DIR, name)).convert("RGBA")


def save(img: Image.Image, *parts: str) -> None:
    path = os.path.join(ROOT, *parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path)
    print("  ->", os.path.relpath(path, ROOT))


def white_silhouette(src: Image.Image, size: int) -> Image.Image:
    """取素材的 alpha 通道，填成纯白，用于系统单色/通知图标。"""
    alpha = src.convert("RGBA").split()[-1].resize((size, size), Image.LANCZOS)
    out = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    out.putalpha(alpha)
    white = Image.new("RGBA", (size, size), (255, 255, 255, 255))
    white.putalpha(alpha)
    return white


def glyph(kind: str, size: int = 96) -> Image.Image:
    """画播放控制通知图标：白色实心图形 + 透明背景。"""
    img = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    d = ImageDraw.Draw(img)
    pad = size * 0.22
    left, top, right, bottom = pad, pad, size - pad, size - pad
    if kind == "play":
        d.polygon(
            [(left, top), (left, bottom), (right, (top + bottom) / 2)],
            fill=(255, 255, 255, 255),
        )
    elif kind == "pause":
        w = (right - left) / 3
        d.rectangle([left, top, left + w, bottom], fill=(255, 255, 255, 255))
        d.rectangle([right - w, top, right, bottom], fill=(255, 255, 255, 255))
    elif kind in ("next", "previous"):
        bar = (right - left) * 0.18
        if kind == "next":
            d.polygon(
                [(left, top), (left, bottom), (right - bar * 1.6, (top + bottom) / 2)],
                fill=(255, 255, 255, 255),
            )
            d.rectangle([right - bar, top, right, bottom], fill=(255, 255, 255, 255))
        else:
            d.polygon(
                [(right, top), (right, bottom), (left + bar * 1.6, (top + bottom) / 2)],
                fill=(255, 255, 255, 255),
            )
            d.rectangle([left, top, left + bar, bottom], fill=(255, 255, 255, 255))
    return img


def main() -> None:
    flat = load("app_icon_1024.png")
    squircle = load("app_icon_squircle_1024.png")
    mark = load("app_icon_mark_1024.png")

    print("web 图标")
    for name, size in {
        "Icon-192.png": 192,
        "Icon-512.png": 512,
        "Icon-maskable-192.png": 192,
        "Icon-maskable-512.png": 512,
    }.items():
        save(squircle.resize((size, size), Image.LANCZOS), "web", "icons", name)
    save(squircle.resize((32, 32), Image.LANCZOS), "web", "favicon.png")

    print("Android 图标")
    main_dir = os.path.join("android", "app", "src", "main")
    save(flat.resize((512, 512), Image.LANCZOS), main_dir, "ic_launcher-playstore.png")
    save(
        white_silhouette(mark, 432),
        main_dir,
        "res",
        "drawable",
        "ic_launcher_monochrome.png",
    )

    print("Android 媒体通知图标")
    for kind, name in {
        "play": "audio_service_play_arrow.png",
        "pause": "audio_service_pause.png",
        "next": "audio_service_skip_next.png",
        "previous": "audio_service_skip_previous.png",
    }.items():
        save(glyph(kind), main_dir, "res", "drawable", name)


if __name__ == "__main__":
    main()
