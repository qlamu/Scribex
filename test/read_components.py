import subprocess
import sys
from pathlib import Path

from pypdf import PdfReader


def check_pixel(pixels, x, y, expected, tolerance=1):
    start = 3 * (110 * y + x)
    actual = pixels[start:start + 3]
    assert all(abs(a - b) <= tolerance for a, b in zip(actual, expected)), (x, y, list(actual))


reference = None
for path in sys.argv[1:]:
    pages = PdfReader(path, strict=True).pages
    assert len(pages) == 2
    prefix = Path(path).with_suffix("")
    subprocess.run(["pdftoppm", "-r", "72", path, prefix], check=True)

    for i, page in enumerate(pages, 1):
        objects = page["/Resources"]["/XObject"]
        assert set(objects) == {"/Component1", "/Component2", "/PageHeader", "/Im1"}
        icon = objects["/Component1"]
        badge = objects["/Component2"]
        assert icon["/BBox"] == [0, 0, 20, 10] and badge["/BBox"] == [0, 0, 40, 20]
        assert set(icon["/Resources"]["/XObject"]) == {"/Im1"}
        assert "/GS1" in icon["/Resources"]["/ExtGState"]
        assert "/Sh1" in icon["/Resources"]["/Shading"]
        assert badge["/Resources"]["/XObject"]["/Component1"].indirect_reference == icon.indirect_reference
        header_objects = objects["/PageHeader"]["/Resources"]["/XObject"]
        assert header_objects["/Component2"].indirect_reference == badge.indirect_reference
        assert pages[0]["/Resources"]["/XObject"]["/Component2"].indirect_reference == badge.indirect_reference
        assert page.extract_text().count("Α") == 2

        _, size, _, pixels = Path(f"{prefix}-{i}.ppm").read_bytes().split(b"\n", 3)
        assert size == b"110 90" and len(pixels) == 110 * 90 * 3
        if reference is None:
            reference = pixels
        assert pixels == reference
        for x, y in [(10, 5), (20, 40), (95, 52)]:
            check_pixel(pixels, x, y, (127, 128, 0))
        for x, y in [(12, 10), (24, 50), (95, 57)]:
            check_pixel(pixels, x, y, (0, 0, 128), 8)
        # Oversized red backgrounds are clipped to each form's local box.
        for x, y in [(1, 5), (2, 40), (83, 52), (106, 52)]:
            check_pixel(pixels, x, y, (255, 255, 255))
