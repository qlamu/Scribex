import sys

from pypdf import PdfReader

url = sys.argv[-1]
expected = [
    (["intro", "one", "two", "1 / 3"], [], []),
    (["Shipments", "ID", "XABCDEFG", "HIJKLMNO", "PQRSTUVW", "XYZabcde", "2 / 3"],
     ["ABCDEFG", "HIJKLMNO", "PQRSTUVW", "XYZabcde"],
     [[29, 65, 71, 77], [23, 53, 71, 65], [23, 41, 71, 53], [23, 29, 71, 41]]),
    (["ID", "f!", "3 / 3"], ["f"], [[59, 79, 65, 91]]),
]

for path in sys.argv[1:-1]:
    pages = PdfReader(path, strict=True).pages
    assert len(pages) == len(expected)
    for page, (lines, styled, rectangles) in zip(pages, expected):
        extracted = page.extract_text().splitlines()
        assert extracted == lines, (path, extracted)
        annotations = [ref.get_object() for ref in page.get("/Annots", [])]
        assert [a["/Rect"] for a in annotations] == rectangles
        for a in annotations:
            assert a["/Subtype"] == "/Link"
            assert a["/A"]["/S"] == "/URI" and a["/A"]["/URI"] == url
        runs = []
        for args, op in page.get_contents().operations:
            if op == b"rg":
                color = tuple(args)
            elif op == b"Tf":
                font = page["/Resources"]["/Font"][args[0]]["/BaseFont"]
            elif op == b"Td":
                x, y = args
            elif op == b"Tj" and (font, color) == ("/Courier-Bold", (1, 0, 0)):
                runs.append((args[0], x, y))
        assert runs == [(s, r[0], r[1] + 2) for s, r in zip(styled, rectangles)]
