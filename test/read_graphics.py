import subprocess
import sys
from pathlib import Path

from pypdf import PdfReader


def check_pixel(pixels, x, y, expected, tolerance=1):
    start = 3 * (y * 180 + x)
    actual = pixels[start:start + 3]
    assert all(abs(a - b) <= tolerance for a, b in zip(actual, expected)), (x, y, list(actual), expected)


white = (255, 255, 255)
black = (0, 0, 0)
reference = None

for path in sys.argv[1:]:
    pages = PdfReader(path, strict=True).pages
    assert len(pages) == 2
    prefix = Path(path).with_suffix("")
    subprocess.run(["pdftoppm", "-r", "72", path, prefix], check=True)

    for i, page in enumerate(pages, 1):
        resources = page["/Resources"]
        assert len(resources["/Shading"]) == 3
        assert len(resources["/ExtGState"]) == 2
        header = resources["/XObject"]["/PageHeader"]["/Resources"]
        for key in ["/Shading", "/ExtGState"]:
            for name in header[key]:
                assert header[key][name].indirect_reference == resources[key][name].indirect_reference

        magic, size, maximum, pixels = Path(f"{prefix}-{i}.ppm").read_bytes().split(b"\n", 3)
        assert (magic, size, maximum) == (b"P6", b"180 150", b"255")
        assert len(pixels) == 180 * 150 * 3
        if reference is None:
            reference = pixels
        assert pixels == reference

        check_pixel(pixels, 90, 5, (191, 191, 191), 3)
        check_pixel(pixels, 20, 30, (255, 0, 0))
        check_pixel(pixels, 40, 23, white)
        check_pixel(pixels, 30, 50, white)
        check_pixel(pixels, 85, 45, (0, 0, 255))
        check_pixel(pixels, 85, 25, white)
        check_pixel(pixels, 120, 35, (255, 127, 127))
        check_pixel(pixels, 108, 35, (191, 191, 191))
        check_pixel(pixels, 11, 71, white)
        check_pixel(pixels, 50, 70, black)
        check_pixel(pixels, 30, 90, (128, 128, 0), 6)
        check_pixel(pixels, 70, 90, (0, 128, 128), 6)
        check_pixel(pixels, 130, 90, black, 8)
        check_pixel(pixels, 145, 90, (128, 128, 128), 8)
        check_pixel(pixels, 130, 110, white)
        check_pixel(pixels, 50, 130, (127, 127, 127))
        check_pixel(pixels, 130, 130, black)
