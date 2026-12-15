import sys

from pypdf import PdfReader


def links(page):
    return [ref.get_object() for ref in page.get("/Annots", [])]


def target(reader, dest):
    assert dest.typ == "/XYZ"
    return reader.get_destination_page_number(dest), dest.left, dest.top


def check_outline(reader, offset):
    summary, children, end = reader.outline
    details, [item], notes = children
    outline = [summary, details, item, notes, end]
    assert [entry.title for entry in outline] == ["Summary", "Détails", "Item", "Notes", "End"]
    assert [target(reader, entry) for entry in outline] == [
        (offset, 20, 110), (offset + 1, 20, 110), (offset + 1, 20, 62),
        (offset + 1, 20, 52), (offset + 2, 20, 110),
    ]
    root = reader.root_object["/Outlines"]
    first = root["/First"]
    assert root["/Count"] == 5 and first["/Count"] == 3
    assert first["/First"]["/Count"] == 1
    assert first["/Next"].indirect_reference == root["/Last"].indirect_reference
    assert first["/Last"]["/Prev"].indirect_reference == first["/First"].indirect_reference
    assert first["/First"]["/First"]["/Parent"].indirect_reference == first["/First"].indirect_reference

    names = reader.named_destinations
    summary_page, table_page, last_page = list(reader.pages)[offset:]
    assert "Détails" in table_page.extract_text() and "Détails" not in summary_page.extract_text()
    assert "End" in last_page.extract_text()
    [forward] = links(summary_page)
    assert forward["/Dest"] == "détails"
    assert target(reader, names[forward["/Dest"]]) == target(reader, details)
    back, external, page_one = links(table_page)
    assert target(reader, names[back["/Dest"]]) == target(reader, summary)
    assert external["/A"]["/URI"] == "https://example.org"
    assert reader.get_destination_page_number(names[page_one["/Dest"]]) == 0
    assert target(reader, names["end"]) == target(reader, end)
    if offset:
        contents = reader.pages[0]
        assert "Index" in contents.extract_text()
        assert [target(reader, names[a["/Dest"]]) for a in links(contents)] == [
            target(reader, entry) for entry in outline
        ]
        assert [a["/Rect"][0] for a in links(contents)] == [20, 34, 48, 34, 20]


def check_overflow(reader):
    assert len(reader.pages) == 12
    assert len(reader.outline) == 10
    contents = list(reader.pages)[:2]
    assert [len(links(page)) for page in contents] == [4, 6]
    for i, annot in enumerate(links(contents[0]) + links(contents[1]), 1):
        assert annot["/Dest"] == f"s{i}"
        assert target(reader, reader.named_destinations[annot["/Dest"]]) == (i + 1, 20, 80)
    for page, numbers in zip(contents, [range(3, 7), range(7, 13)]):
        # Page numbers are separate, right-aligned text runs.
        runs = [str(args[0]) for args, op in page.get_contents().operations if op == b"Tj"]
        assert [s for s in runs if s.isdigit()] == list(map(str, numbers)), runs
    assert [a["/Dest"] for a in links(reader.pages[2])] == ["s10", "s10"]


mode = sys.argv[1]
for path in sys.argv[2:]:
    reader = PdfReader(path, strict=True)
    for i, page in enumerate(reader.pages, 1):
        assert f"{i} / {len(reader.pages)}" in page.extract_text()
    if mode == "overflow":
        check_overflow(reader)
    else:
        check_outline(reader, int(mode == "contents"))
