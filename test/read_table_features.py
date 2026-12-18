import sys

from pypdf import PdfReader


def children(node):
    return [child.get_object() for child in node["/K"]]


for path in sys.argv[1:]:
    pdf = PdfReader(path, strict=True)
    first, last = pdf.pages
    texts = [page.extract_text() for page in pdf.pages]
    for text in texts:
        for label in ["Ref", "Details", "West", "Net"]:
            assert text.count(label) == 1, texts
    for n in range(1, 6):
        assert texts[n > 3].count(f"Part{n}") == 1, texts
    assert "Sum" not in texts[0] and texts[1].count("Sum") == 1
    assert "/Annots" not in first
    link, = last["/Annots"]
    assert link.get_object()["/Rect"] == [74, 44, 104, 54], link
    for page, count in zip(pdf.pages, (3, 2)):
        ops = page.get_contents().operations
        assert sum(op == b"rg" and args == [1, 0, 0] for args, op in ops) == count

    document, = children(pdf.root_object["/StructTreeRoot"])
    outer, = children(document)
    labels, group, row = children(outer)
    header, = children(group)
    assert header["/S"] == "/TH" and header["/A"]["/ColSpan"] == 2
    assert header["/A"]["/Scope"] == "/Row"
    ref, details = children(row)
    inner, = children(details)
    assert details["/S"] == "/TD" and inner["/S"] == "/Table"
    assert len(children(inner)) == 7
    assert [cell["/S"] for cell in children(children(inner)[0])] == ["/TH", "/TH"]

    part = children(children(inner)[4])[0]
    owner, = children(part)
    assert owner["/S"] == "/Link" and owner["/Alt"] == "Part4"
    assert owner.raw_get("/P") == part.indirect_reference
    text, obj = children(owner)
    assert text["/Type"] == "/MCR" and text.raw_get("/Pg") == last.indirect_reference
    assert obj["/Type"] == "/OBJR" and obj.raw_get("/Obj") == link
    assert obj.raw_get("/Pg") == last.indirect_reference
