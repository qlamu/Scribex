import sys

from pypdf import PdfReader


for path in sys.argv[1:]:
    reader = PdfReader(path, strict=True)
    intro, first, last = reader.pages
    assert intro.extract_text().splitlines() == ["Report", "Intro", "Private"]
    for mark in [reader.outline[0], reader.named_destinations["start"]]:
        assert reader.get_destination_page_number(mark) == 1
        assert (mark.left, mark.top) == (85, 105)

    for page, ids, frame in [
        (first, range(1, 5), (80.5, 30.5, 119, 79)),
        (last, range(5, 7), (80.5, 58.5, 119, 51)),
    ]:
        expected = ["Report", "Key", *[f"ID{i}" for i in ids]]
        if page is last:
            expected.append("After")
        assert page.extract_text().splitlines() == expected + ["Private"]
        rectangles = [tuple(args) for args, op in page.get_contents().operations if op == b"re"]
        assert rectangles[0] == frame
        links = [ref.get_object() for ref in page["/Annots"]]
        assert [link["/Dest"] for link in links] == ["start"] * len(ids)
        assert [link["/Rect"] for link in links] == [
            [87, 79 - 14 * i, 105, 89 - 14 * i] for i in range(len(ids))
        ]
