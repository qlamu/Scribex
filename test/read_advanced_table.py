import subprocess
import sys
from pathlib import Path

from pypdf import PdfReader


def check_pixels(path, samples):
    _, size, _, pixels = path.read_bytes().split(b"\n", 3)
    assert size == b"240 144"
    for (x, y), color in samples.items():
        start = 3 * (y * 240 + x)
        actual = pixels[start:start + 3].hex()
        assert actual == color, (path, x, y, actual, color)


for path in sys.argv[1:]:
    first, last = PdfReader(path, strict=True).pages
    assert len(first["/Annots"]) == 1
    assert first["/Annots"][0].get_object()["/Rect"] == [20, 106, 44, 116]
    assert "/Annots" not in last
    for page in [first, last]:
        assert "Item" in page.extract_text()
    assert "Total" not in first.extract_text()
    assert "Pen" in last.extract_text() and last.extract_text().count("Total") == 1

    positions = {}
    for args, op in first.get_contents().operations:
        if op == b"Td":
            position = tuple(args)
        elif op == b"Tj":
            positions[str(args[0])] = position
    assert positions["A"] == (22, 58), positions
    assert positions["Mail"] == (63, 47), positions
    assert positions["1"] == (90, 70), positions
    assert positions["10"] == (206, 70), positions

    # The black separators must stop at the two merged cells.
    prefix = Path(path).with_suffix("")
    subprocess.run(["pdftoppm", "-r", "72", path, prefix], check=True)
    check_pixels(Path(f"{prefix}-1.ppm"), {
        (30, 42): "336633", (42, 76): "ddeeff", (115, 76): "000000",
        (88, 68): "000000", (88, 82): "ffdd88", (160, 82): "bbccdd",
        (132, 82): "000000",
    })
    check_pixels(Path(f"{prefix}-2.ppm"), {
        (40, 40): "ddeeff", (88, 54): "33dd99", (132, 54): "000000",
    })
