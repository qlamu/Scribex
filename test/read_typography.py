import subprocess
import sys
from pathlib import Path

from pypdf import PdfReader

reference = None
for path in sys.argv[1:]:
    reader = PdfReader(path, strict=True)
    text = [page.extract_text() for page in reader.pages]
    assert text == ["AAΑ\nCafé 🚀", "AÁ"], text
    subprocess.run(["pdftoppm", "-r", "96", path, path], check=True)
    pages = [Path(f"{path}-{i}.ppm").read_bytes() for i in [1, 2]]
    if reference is None:
        reference = pages
    assert pages == reference, path
