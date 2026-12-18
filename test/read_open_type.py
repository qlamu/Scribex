"""Check source Unicode and compare full/subset output across both writers."""
from pathlib import Path
from struct import iter_unpack
import subprocess
import sys

import pikepdf
from pypdf import PdfReader


def origins(page):
    """Read the actual CID positions in each text run, in thousandths of an em."""
    for args, op in pikepdf.parse_content_stream(page):
        op = str(op)
        if op == "Tf":
            name, size = args
            font = page.Resources.Font[name].DescendantFonts[0]
            gids = font.CIDToGIDMap.read_bytes()
            start, widths = font.W
            x = y = 0
            run = []
        elif op == "Ts":
            y = args[0] * 1000 / size
        elif op in ("TJ", "Tj"):
            for part in args[0] if op == "TJ" else args:
                if isinstance(part, pikepdf.String):
                    for cid, in iter_unpack(">H", bytes(part)):
                        gid = int.from_bytes(gids[2 * cid:2 * cid + 2], "big")
                        run.append((gid, x, y))
                        x += widths[cid - start]
                else:
                    x -= part
        elif op == "ET":
            yield run


def expected(line, rtl):
    fixture = Path(__file__).with_name("fixtures") / "opentype.tsv"
    words = {}
    for row in fixture.read_text(encoding="utf-8").splitlines():
        _, word, *glyphs = row.split("\t")
        words[word] = [tuple(map(int, item.split(","))) for item in glyphs]

    x = 0
    sequence = line.split()
    for i, word in enumerate(reversed(sequence) if rtl else sequence):
        if i:
            # Both Noto subsets have space at GID 1 with a 260-unit advance.
            yield 1, x, 0
            x += 260
        for gid, advance, dx, dy in words[word]:
            yield gid, x + dx, dy
            x += advance


reference = None
for path in sys.argv[1:]:
    first, second = PdfReader(path, strict=True).pages
    a, b = first.extract_text(), second.extract_text()
    assert a.splitlines() == ["بِتَ سَلَام مُحَمَّد كِتَاب", "क्षि शक्ति हिन्दी नमस्ते कर्म", "क्षि"], repr(a)
    for word in ["शक्ति", "Sample", "بَب", "क्"]:
        assert word in b, repr(b)
    if path.endswith("-false.pdf"):
        # Full embedding preserves the HarfBuzz glyph IDs.
        with pikepdf.open(path) as pdf:
            runs = origins(pdf.pages[0])
            for i, line in enumerate(a.splitlines()[:2]):
                assert next(runs) == list(expected(line, rtl=i == 0)), line
    subprocess.run(["pdftoppm", "-r", "144", path, path], check=True)
    pixels = [Path(f"{path}-{i}.ppm").read_bytes() for i in [1, 2]]
    if reference is None:
        reference = pixels
    assert pixels == reference, path
