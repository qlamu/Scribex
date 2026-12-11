import subprocess
import sys
from pathlib import Path

from pypdf import PdfReader

path = sys.argv[1]
reader = PdfReader(path, strict=True)
images = [page["/Resources"]["/XObject"]["/Im1"] for page in reader.pages]
assert len(images) == 2
assert images[0].indirect_reference == images[1].indirect_reference
assert images[0]["/SMask"]["/ColorSpace"] == "/DeviceGray"

# Sample the centre of every 10-point square over the blue background at 72 dpi.
prefix = str(Path(path).with_suffix(""))
subprocess.run(["pdftoppm", "-r", "72", "-f", "1", "-l", "1", "-singlefile", path, prefix], check=True)
header, size, maximum, pixels = Path(prefix + ".ppm").read_bytes().split(b"\n", 3)
assert (header, size, maximum) == (b"P6", b"120 90", b"255")


def check_pixel(x, y, expected):
    start = 3 * (y * 120 + x)
    actual = pixels[start:start + 3]
    assert len(actual) == 3 and all(abs(a - b) <= 1 for a, b in zip(actual, expected)), (x, y, actual, expected)


for y in range(9):
    for x in range(9):
        alpha = (0, 128, 255)[x % 3] / 255
        rgb = (255 - 13 * x, 17 * y, x + y)
        expected = [round(c * alpha + bg * (1 - alpha)) for c, bg in zip(rgb, (0, 0, 255))]
        check_pixel(10 * x + 5, 10 * y + 5, expected)

check_pixel(95, 5, (0, 0, 255))
check_pixel(105, 5, (0, 128, 127))
check_pixel(115, 5, (255, 255, 0))
