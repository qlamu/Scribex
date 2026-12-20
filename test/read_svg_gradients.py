"""Measure SVG alpha over different backgrounds and inside a reusable component."""

import io
import subprocess
import sys

from PIL import Image
from pypdf import PdfReader

blue, white = (0, 0, 255), (255, 255, 255)
purple, teal = (128, 0, 128), (0, 128, 128)
samples = [
    # Linear fade, its opaque outline and a radial fade with independent stroke.
    (10, 30, white), (35, 30, (64, 0, 191)), (60, 30, purple), (85, 30, (191, 0, 64)),
    (180, 30, (0, 255, 0)), (205, 30, teal), (180, 40, teal), (180, 9, purple),
    # Color interpolation, translated opacity ramp, dash and gap.
    (35, 70, (191, 0, 64)), (155, 70, (64, 0, 191)),
    (60, 100, (64, 0, 191)), (47, 100, blue),
    # The same stroke crosses a white fill and blue background.
    (180, 88, purple), (180, 92, (255, 128, 128)), (180, 110, white),
    (60, 140, (64, 0, 191)),
    # Clipped radial stroke with padded endpoints and a sharp change at 60%.
    (135, 155, blue), (145, 155, teal), (160, 155, purple),
    (180, 155, blue), (215, 155, teal), (180, 170, white),
]
reference = {}
for path in sys.argv[1:]:
    pages = PdfReader(path, strict=True).pages
    assert len(pages) == 2
    for i, page in enumerate(pages, 1):
        resources = page["/Resources"]
        forms = resources["/XObject"]
        assert all(obj.get_object()["/Subtype"] == "/Form" for obj in forms.values())
        assert len([name for name in forms if name.startswith("/Stroke")]) == 6
        states = resources["/ExtGState"]
        masks = [obj.get_object()["/SMask"] for obj in states.values() if "/SMask" in obj.get_object()]
        assert len(masks) == 8, len(masks)
        assert all(m["/G"]["/Group"]["/CS"] == "/DeviceGray" for m in masks)
        data = subprocess.check_output(["pdftoppm", "-r", "72", "-f", str(i), "-singlefile", path])
        assert data == reference.setdefault(i, data)
        image = Image.open(io.BytesIO(data))
        scale, offset = (2, 0) if i == 1 else (1, 10)
        for x, y, expected in samples:
            pixel = image.getpixel((x * scale + offset, y * scale + offset))
            assert max(abs(a - b) for a, b in zip(pixel, expected)) <= 7, (path, i, x, y, expected, pixel)
