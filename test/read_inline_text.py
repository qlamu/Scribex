import sys

from pypdf import PdfReader

normal = ("/Courier", (0, 0, 0))
emphasis = ("/Courier-Bold", (1, 0, 0))
expected = [
    ("ID:ABCDE\nFGHIJKLM", [("ID:", normal), ("ABCDE", emphasis), ("FGHIJKLM", emphasis)]),
    ("NO due", [("NO", emphasis), (" due", normal)]),
]

rects = [[[28, 20, 58, 30], [10, 10, 58, 20]], [[10, 20, 22, 30]]]

for path in sys.argv[1:]:
    pages = PdfReader(path, strict=True).pages
    assert len(pages) == len(expected)
    for page, (text, runs), boxes in zip(pages, expected, rects):
        links = [ref.get_object() for ref in page["/Annots"]]
        assert [link["/Rect"] for link in links] == boxes
        assert all(link["/A"]["/URI"] == "https://example.org/id" for link in links)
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
