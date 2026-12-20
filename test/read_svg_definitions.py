"""Check actual PDF vector resources, clip boundaries and gradient colors."""

import io
import subprocess
import sys

from PIL import Image
from pypdf import PdfReader

white, black = (255, 255, 255), (0, 0, 0)
samples = [
    # Translated group clip and 25% green stop.
    (20, 40, white), (35, 40, (0, 255, 0)), (60, 40, (0, 170, 85)),
    # Object bounding box radial gradient reaches half intensity on both axes.
    (135, 15, white), (180, 40, black), (205, 40, (128, 128, 128)),
    (180, 55, (128, 128, 128)),
    # Rotated gradient with a sharp stop, even-odd hole and dashed stroke.
    (20, 110, (255, 0, 0)), (20, 135, (0, 0, 255)), (60, 120, white),
    (14, 90, black), (20, 89, white),
    # Compound clip, template stops, 50% fill opacity and a solid sibling.
    (155, 120, (159, 159, 159)), (180, 120, white), (205, 120, (223, 223, 223)),
    (125, 120, white), (120, 80, black),
]
reference = {}
for path in sys.argv[1:]:
    pages = PdfReader(path, strict=True).pages
    assert len(pages) == 2
    for i, page in enumerate(pages, 1):
        resources = page["/Resources"]
        assert not resources["/XObject"]
        assert sorted(obj.get_object()["/ShadingType"] for obj in resources["/Shading"].values()) == [2, 2, 2, 3]
        data = subprocess.check_output(["pdftoppm", "-r", "72", "-f", str(i), "-singlefile", path])
        assert data == reference.setdefault(i, data)
        image = Image.open(io.BytesIO(data))
        for x, y, expected in samples:
            pixel = image.getpixel((x, y))
            assert max(abs(a - b) for a, b in zip(pixel, expected)) <= 6, (path, i, x, y, expected, pixel)
