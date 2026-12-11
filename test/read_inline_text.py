import sys

from pypdf import PdfReader

normal = ("/Courier", (0, 0, 0))
emphasis = ("/Courier-Bold", (1, 0, 0))
expected = [
    ("ID:ABCDE\nFGHIJKLM", [("ID:", normal), ("ABCDE", emphasis), ("FGHIJKLM", emphasis)]),
    ("NO due", [("NO", emphasis), (" due", normal)]),
]

for path in sys.argv[1:]:
    pages = PdfReader(path, strict=True).pages
    assert len(pages) == len(expected)
    for page, (text, runs) in zip(pages, expected):
        assert page.extract_text() == text
        found = []
        for args, op in page.get_contents().operations:
            if op == b"rg":
                color = tuple(args)
            elif op == b"Tf":
                font = page["/Resources"]["/Font"][args[0]]["/BaseFont"]
            elif op == b"Tj":
                found.append((args[0], (font, color)))
        assert found == runs, (found, runs)
