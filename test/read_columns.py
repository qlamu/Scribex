import sys

from pypdf import PdfReader


def check_page(page, expected, index):
    positions = []
    for args, op in page.get_contents().operations:
        if op == b"Td":
            xy = tuple(args)
        elif op == b"Tj":
            positions.append((str(args[0]), *xy))
    assert positions[:-1] == expected, positions
    assert positions[-1][0] == f"{index} / 4"
    text = page.extract_text()
    assert text.count("Report") == text.count("Private") == 1
    return [ref.get_object() for ref in page.get("/Annots", [])]


for path in sys.argv[1:]:
    reader = PdfReader(path, strict=True)
    first, second, third, fourth = reader.pages
    jump, right = reader.outline
    for bookmark, key, page, x, y in [(jump, "jump", 0, 120, 100), (right, "right", 2, 150, 110)]:
        for dest in [bookmark, reader.named_destinations[key]]:
            assert (reader.get_destination_page_number(dest), dest.left, dest.top) == (page, x, y)

    # Kept groups use a translation matrix. Td inside the group is in its
    # original frame, while annotation rectangles are in page coordinates.
    links = check_page(first, [
        *[(letter, 20, 90 - i * 10) for i, letter in enumerate("abcdef")],
        ("Jump", 20, 100), ("next", 20, 90),
        ("Key", 122, 68), ("Row1", 122, 54), ("Row2", 122, 40),
    ], 1)
    assert [a["/Dest"] for a in links] == ["right"] * 3
    assert links[0]["/Rect"] == [120, 90, 144, 100]
    assert [tuple(args) for args, op in first.get_contents().operations if op == b"cm"] == [
        (1, 0, 0, 1, 100, -10)
    ]
    links = check_page(second, [
        ("Key", 22, 98), *[(f"Row{i+3}", 22, 84 - i * 14) for i in range(4)],
        ("Key", 122, 98), ("Row7", 122, 84), ("Row8", 122, 70), ("full", 20, 30),
    ], 2)
    assert [a["/Rect"][0] for a in links] == [22] * 4 + [122] * 2
    [back] = check_page(third, [
        *[(f"Left{i+1}", 20, 100 - i * 10) for i in range(8)], ("Right", 150, 100),
    ], 3)
    assert back["/Dest"] == "jump" and back["/Rect"] == [150, 100, 180, 110]
    assert not check_page(fourth, [("Left9", 20, 100), ("Left10", 20, 90), ("last", 20, 80)], 4)
