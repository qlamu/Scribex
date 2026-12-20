"""Check actual line breaks and link geometry in both writers."""

import sys

from pypdf import PdfReader


def runs(page):
    result = []
    for args, op in page.get_contents().operations:
        if op == b"Td":
            origin = tuple(args)
        elif op == b"Tj":
            result.append((str(args[0]), *origin))
    return result


for path in sys.argv[1:]:
    first, second, table, fonts = PdfReader(path, strict=True).pages
    left = [("hyphen-", 10, 24), ("ation", 10, 12)]
    assert runs(first) == left + [("hyphen-", 58, 24), ("ation", 58, 12)]
    assert runs(second) == left
    assert runs(table)[2:] == [
        ("hyphen-", 12, 56), ("ation", 12, 44),
        ("hyphena", 58, 56), ("tion", 58, 44),
    ]
    assert fonts.extract_text().splitlines() == ["hyphen-", "ation"] * 2
    links = [ref.get_object()["/Rect"] for ref in fonts["/Annots"]]
    assert links == [[10, 44, 52, 56], [10, 32, 40, 44]]
