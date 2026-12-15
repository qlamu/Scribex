"""Check all generated PDF streams and objects with libqpdf, without recovery."""

import sys
from pathlib import Path

import pikepdf


paths = []
for arg in sys.argv[1:]:
    path = Path(arg)
    paths.extend(sorted(path.rglob("*.pdf")) if path.is_dir() else [path])

checked = pages = 0
for path in paths:
    # Failed-write tests deliberately leave the original destination intact.
    if path.stat().st_size == 8 and path.read_bytes() == b"original":
        continue
    with pikepdf.Pdf.open(path, attempt_recovery=False) as pdf:
        errors = pdf.check_pdf_syntax() + pdf.get_warnings()
        if errors or not len(pdf.pages):
            raise ValueError(f"{path} failed structural checks: {errors}")
        checked += 1
        pages += len(pdf.pages)

if not checked:
    raise SystemExit("No PDFs to check")
print(f"Checked {checked} PDFs containing {pages} pages")
