import subprocess
import sys
from pathlib import Path

from pypdf import PdfReader

white = (255, 255, 255)
blue = (0, 0, 255)
reference = {}
for path in sys.argv[1:]:
    pages = PdfReader(path, strict=True).pages
    assert len(pages) == 2
    prefix = Path(path).with_suffix("")
    subprocess.run(["pdftoppm", "-r", "72", path, prefix], check=True)

    for i, width in enumerate([180, 200], 1):
        content = pages[i - 1].get_contents().get_data()
        assert b" Do" not in content and b" c " in content
        header, size, maximum, data = Path(f"{prefix}-{i}.ppm").read_bytes().split(b"\n", 3)
        assert (header, size, maximum) == (b"P6", f"{width} {width - 60}".encode(), b"255")
        assert data == reference.setdefault(i, data)
        for x, y, expected in [
            (8, 30, white), (13, 17, white), (15, 25, (255, 0, 0)), (30, 40, white),
            (55, 25, blue), (70, 40, (128, 128, 255)),
            (111, 21, white), (115, 40, blue), (130, 40, (128, 128, 255)),
            (15, 86, white), (40, 90, (0, 255, 0)), (165, 95, (0, 0, 0)),
        ]:
            start = 3 * (width * y + x)
            actual = data[start:start + 3]
            assert len(actual) == 3 and all(abs(a - b) <= 2 for a, b in zip(actual, expected)), (
                path, i, x, y, actual, expected
            )
