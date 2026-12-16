import subprocess
import sys
from pathlib import Path

from pypdf import PdfReader

red, blue, white = (255, 0, 0), (0, 0, 255), (255, 255, 255)
reference = {}
for path in sys.argv[1:]:
    pages = PdfReader(path, strict=True).pages
    assert len(pages) == 3
    assert all(text in pages[2].extract_text() for text in ("East", "West", "Jan", "-2"))
    prefix = Path(path).with_suffix("")
    subprocess.run(["pdftoppm", "-r", "72", path, prefix], check=True)

    for i, width in enumerate([320, 320, 360], 1):
        assert b" Do" not in pages[i - 1].get_contents().get_data()
        header, size, maximum, data = Path(f"{prefix}-{i}.ppm").read_bytes().split(b"\n", 3)
        assert (header, size, maximum) == (b"P6", f"{width} {int(pages[i-1].mediabox.height)}".encode(), b"255")
        assert data == reference.setdefault(i, data)
        if i != 2:
            continue
        for x, y, expected in [
            (35, 40, red), (35, 85, white), (85, 40, white), (85, 85, red),
            (135, 13, red), (160, 50, white), (260, 50, (255, 199, 199)),
            (35, 160, blue), (85, 160, red), (160, 160, (0, 255, 0)),
            (200, 160, red), (235, 135, blue)
        ]:
            start = 3 * (width * y + x)
            actual = data[start:start + 3]
            assert all(abs(a - b) <= 2 for a, b in zip(actual, expected)), (
                path, i, x, y, actual, expected
            )
