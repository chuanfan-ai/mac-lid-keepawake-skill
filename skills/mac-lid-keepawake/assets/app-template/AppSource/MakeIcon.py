#!/usr/bin/env python3
from pathlib import Path
import subprocess
import sys

from PIL import Image, ImageDraw


def rounded_rectangle(draw, xy, radius, fill):
    draw.rounded_rectangle(xy, radius=radius, fill=fill)


def make_base(size):
    scale = size / 1024
    image = Image.new("RGB", (size, size), (242, 241, 235))
    draw = ImageDraw.Draw(image)

    rounded_rectangle(draw, (48 * scale, 48 * scale, 976 * scale, 976 * scale), 190 * scale, (22, 79, 58))
    rounded_rectangle(draw, (110 * scale, 112 * scale, 914 * scale, 910 * scale), 150 * scale, (246, 244, 235))
    rounded_rectangle(draw, (170 * scale, 238 * scale, 854 * scale, 652 * scale), 60 * scale, (32, 41, 48))
    rounded_rectangle(draw, (214 * scale, 284 * scale, 810 * scale, 606 * scale), 34 * scale, (48, 67, 73))
    rounded_rectangle(draw, (116 * scale, 690 * scale, 908 * scale, 782 * scale), 42 * scale, (32, 41, 48))

    bolt = [
        (540 * scale, 190 * scale),
        (404 * scale, 508 * scale),
        (520 * scale, 508 * scale),
        (468 * scale, 822 * scale),
        (650 * scale, 430 * scale),
        (530 * scale, 430 * scale),
    ]
    draw.polygon(bolt, fill=(235, 188, 61))

    draw.arc((266 * scale, 278 * scale, 758 * scale, 770 * scale), 205, 335, fill=(19, 142, 90), width=max(8, int(42 * scale)))
    return image


def save_iconset(target):
    target = Path(target)
    target.parent.mkdir(parents=True, exist_ok=True)
    iconset = target.parent / "AppIcon.iconset"
    if iconset.exists():
        for item in iconset.iterdir():
            item.unlink()
    else:
        iconset.mkdir()
    specs = [
        (16, "icon_16x16.png"),
        (32, "icon_16x16@2x.png"),
        (32, "icon_32x32.png"),
        (64, "icon_32x32@2x.png"),
        (128, "icon_128x128.png"),
        (256, "icon_128x128@2x.png"),
        (256, "icon_256x256.png"),
        (512, "icon_256x256@2x.png"),
        (512, "icon_512x512.png"),
        (1024, "icon_512x512@2x.png"),
    ]
    base = make_base(1024)
    for size, name in specs:
        resized = base.resize((size, size), Image.Resampling.LANCZOS)
        resized.save(iconset / name)
    subprocess.run(["/usr/bin/iconutil", "-c", "icns", str(iconset), "-o", str(target)], check=True)
    for item in iconset.iterdir():
        item.unlink()
    iconset.rmdir()


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage: MakeIcon.py <output.icns>", file=sys.stderr)
        sys.exit(2)
    save_iconset(sys.argv[1])
