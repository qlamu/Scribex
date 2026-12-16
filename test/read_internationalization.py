"""Compare shaped text with independently specified visual glyph sequences."""

import subprocess
import sys
from pathlib import Path

from pypdf import PdfReader

reference = None
for path in sys.argv[1:]:
    reader = PdfReader(path, strict=True)
    assert len(reader.pages) == 4
    shaped, literal, columns, table = reader.pages
    lines = shaped.extract_text().splitlines()
    assert lines[:3] == ["שלום עולם", "مرحبا بالعالم", "سلام"], lines
    assert lines[-1] == "Αθήνα · Москва"
    # The same glyph has distinct CIDs for literal and shaped lam-alef.
    font = shaped["/Resources"]["/Font"]["/F1"].get_object()
    cmap = font["/ToUnicode"].get_data()
    assert b"<06440627>" in cmap and b"<FEFC>" in cmap
    assert "q\u0301" in columns.extract_text()
    link, = [ref.get_object() for ref in columns["/Annots"]]
    left, bottom, right, top = link["/Rect"]
    assert link["/Dest"] == "cities" and 290 < left < 300 and right == 340
    assert (bottom, top) == (192, 220)
    text = table.extract_text()
    for word in ["دبي", "ירושלים", "Αθήνα", "B12"]:
        assert word in text, text

    subprocess.run(["pdftoppm", "-r", "96", path, path], check=True)
    pages = [Path(f"{path}-{i}.ppm").read_bytes() for i in range(1, 5)]
    assert pages[0] == pages[1], path
    if reference is None:
        reference = pages
    assert reference == pages, path
