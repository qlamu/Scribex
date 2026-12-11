import sys

from pypdf import PdfReader

reader = PdfReader(sys.argv[1], strict=True)
assert len(reader.pages) == 2
for page, text, footer in zip(reader.pages, ["AΑ", "🚀"], ["1 / 2", "2 / 2"]):
    extracted = page.extract_text().splitlines()
    assert extracted == [text, footer], extracted
