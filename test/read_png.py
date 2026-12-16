import subprocess
import sys
from pathlib import Path

from pypdf import PdfReader

path = sys.argv[1]
reader = PdfReader(path, strict=True)
assert len(reader.pages) == 2
for name in ["/Im1", "/Im2"]:
    images = [page["/Resources"]["/XObject"][name] for page in reader.pages]
    assert images[0].indirect_reference == images[1].indirect_reference
    assert images[0]["/SMask"]["/ColorSpace"] == "/DeviceGray"


def render(page):
    prefix = str(Path(path).with_suffix("")) + f"-{page}"
    subprocess.run(["pdftoppm", "-r", "72", "-f", str(page), "-singlefile", path, prefix], check=True)
    header, size, maximum, data = Path(prefix + ".ppm").read_bytes().split(b"\n", 3)
    assert (header, size, maximum) == (b"P6", b"120 90", b"255")
    return data


def check_pixel(x, y, expected):
    start = 3 * (y * 120 + x)
    actual = pixels[start:start + 3]
    assert len(actual) == 3 and all(abs(a - b) <= 1 for a, b in zip(actual, expected)), (x, y, actual, expected)


# Sample the centre of every 10-point square over the blue background at 72 dpi.
pixels = render(1)
for y in range(9):
    for x in range(9):
        alpha = (0, 128, 255)[x % 3] / 255
        rgb = (255 - 13 * x, 17 * y, x + y)
        expected = [round(c * alpha + bg * (1 - alpha)) for c, bg in zip(rgb, (0, 0, 255))]
        check_pixel(10 * x + 5, 10 * y + 5, expected)

check_pixel(95, 5, (0, 0, 255))
check_pixel(105, 5, (0, 128, 127))
check_pixel(115, 5, (255, 255, 0))

# Right, centre and left crops of yellow, translucent green and transparent pixels.
pixels = render(2)
blue = (0, 0, 255)
check_pixel(25, 25, (255, 255, 0))
check_pixel(11, 11, blue)
check_pixel(45, 25, blue)
check_pixel(65, 25, (0, 128, 127))
check_pixel(85, 25, blue)
check_pixel(105, 25, blue)

# Contain rounds the image itself, inset five points from the top of its box.
check_pixel(85, 47, blue)
check_pixel(98, 51, blue)
check_pixel(85, 52, (255, 255, 0))
check_pixel(55, 65, (0, 128, 127))
# A later image outside every clip must still have visible red pixels.
assert pixels[3 * (81 * 120 + 113)] > 100
