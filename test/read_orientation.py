"""Use Pillow's EXIF interpretation as an independent reference for Poppler."""

import io
from pathlib import Path
import subprocess
import sys

from PIL import Image, ImageOps


def fixtures(directory):
    # Eight distinct tiles expose mirrors as well as quarter turns.
    colors = [(190, 45, 28), (246, 139, 34), (248, 213, 87), (0, 122, 114),
              (76, 49, 142), (46, 103, 191), (109, 188, 219), (33, 41, 52)]
    tiles = Image.new("RGBA", (96, 48))
    for i, color in enumerate(colors):
        x, y = i % 4 * 24, i // 4 * 24
        alpha = {0: 0, 5: 128}.get(i, 255)
        tiles.paste((*color, alpha), (x, y, x + 24, y + 24))
    for n in range(1, 9):
        exif = Image.Exif()
        exif[0x0112] = n
        tiles.convert("RGB").save(directory / f"{n}.jpg", exif=exif, quality=98, subsampling=0)
        tiles.save(directory / f"{n}.png", exif=exif)


def check(directory, pdf, page, ext):
    ppm = subprocess.check_output(["pdftoppm", "-r", "72", "-f", str(page), "-singlefile", pdf])
    actual = Image.open(io.BytesIO(ppm))
    assert actual.size == (448, 896)
    box = (96, 96)
    for n in range(1, 9):
        with Image.open(directory / f"{n}.{ext}") as source:
            raw = source.convert("RGBA")
            upright = ImageOps.exif_transpose(source).convert("RGBA")
        expected = [
            ImageOps.pad(raw, box),
            ImageOps.pad(upright, box, centering=(1, 0)),
            ImageOps.fit(upright, box, centering=(0, 0)),
            ImageOps.fit(upright, box, centering=(1, 1)),
        ]
        for column, image in enumerate(expected):
            x, y = 8 + 112 * column, 8 + 112 * (n - 1)
            reference = Image.alpha_composite(Image.new("RGBA", box, "white"), image)
            # Compare inside each tile, clear of resampling and rounded edges.
            for dx in range(12, 96, 24):
                for dy in range(12, 96, 24):
                    want = reference.getpixel((dx, dy))[:3]
                    got = actual.getpixel((x + dx, y + dy))
                    assert max(abs(a - b) for a, b in zip(want, got)) <= 5, (
                        pdf, ext, n, column, dx, dy, want, got
                    )
            if column >= 2:
                for dx, dy in [(1, 1), (94, 94), (-4, 48), (48, -4)]:
                    assert actual.getpixel((x + dx, y + dy)) == (255, 255, 255)


directory = Path(sys.argv[1])
if len(sys.argv) == 2:
    fixtures(directory)
for path in sys.argv[2:]:
    check(directory, path, 1, "jpg")
    check(directory, path, 2, "png")
