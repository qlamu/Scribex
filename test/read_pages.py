import sys

from pypdf import PdfReader


def target(reader, dest):
    return reader.get_destination_page_number(dest), dest.left, dest.top


for path in sys.argv[1:]:
    reader = PdfReader(path, strict=True)
    assert len(reader.pages) == 5
    for i, page in enumerate(reader.pages, 1):
        wide = i in (3, 4)
        w, h, top = (300, 240, 20) if wide else (240, 300, 24)
        assert list(page.mediabox) == [0, 0, w, h]
        lines = page.extract_text().splitlines()
        assert lines[0] == ("Cover" if i == 2 else "Report"), lines
        assert ("Private" in lines) == (i != 2), lines
        assert lines[-1] == f"Page {i} of 5", lines
        ops = page.get_contents().operations
        xy = [args for args, op in ops if op == b"Td"]
        assert xy[-1][0] == (w - 66) / 2
        assert abs(float(xy[-1][1]) - (h - top / 2 - 10 / 3)) < 0.0001
        assert [args for args, op in ops if op == b"rg"][-1] == [1, 0, 0]
        forms = page["/Resources"]["/XObject"]
        header = next(args[0] for args, op in ops if op == b"Do")
        left = 30 if wide else 24
        height = 38 if i == 2 else 16
        assert forms[header]["/BBox"] == [left, h - top - height, w - left, h - top]
        if i > 1:
            assert xy[0] == [left, h - top - height - 11]
    assert [target(reader, item) for item in reader.outline] == [(1, 24, 238), (2, 30, 204)]
    names = reader.named_destinations
    assert target(reader, names["wide"]) == (2, 30, 204)
    forward = reader.pages[1]["/Annots"][0].get_object()
    assert target(reader, names[forward["/Dest"]]) == (2, 30, 240)
    assert reader.pages[4]["/Annots"][0].get_object()["/Dest"] == "wide"
