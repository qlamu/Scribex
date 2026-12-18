"""Walk both directions between the structure tree and painted page content."""

import subprocess
import sys
from pathlib import Path

from pypdf import PdfReader


def render(path):
    subprocess.run(["pdftoppm", "-r", "72", path, path], check=True)
    return [p.read_bytes() for p in sorted(Path(path).parent.glob(Path(path).name + "-*.ppm"))]


def check(path):
    reader = PdfReader(path, strict=True)
    catalog = reader.root_object
    assert catalog["/MarkInfo"]["/Marked"] and catalog["/Lang"] == "en-GB"
    root = catalog["/StructTreeRoot"]
    nums = root["/ParentTree"]["/Nums"]
    keys = nums[::2]
    assert keys == sorted(set(keys)) and root["/ParentTreeNextKey"] == max(keys) + 1
    parents_by_key = dict(zip(keys, nums[1::2]))
    page_numbers = {}

    marked = {}
    for i, page in enumerate(reader.pages):
        page_numbers[page["/StructParents"]] = i
        parents = parents_by_key.pop(page["/StructParents"])
        active = None
        count = 0
        for args, op in page.get_contents().operations:
            if op == b"BDC":
                assert active is None
                role, props = args
                assert props["/MCID"] == count
                parent = parents[count].get_object()
                assert parent["/S"] == role
                active = []
                marked[i, count] = (parent.indirect_reference, active)
                count += 1
            elif op == b"BMC":
                assert active is None and args == ["/Artifact"]
                active = []
            elif op == b"EMC":
                assert active is not None
                active = None
            elif op in (b"Tj", b"Do", b"S", b"f"):
                assert active is not None
                if op == b"Tj":
                    active.append(str(args[0]))
        assert active is None and count == len(parents)

    def visit(ref, parent):
        item = ref.get_object()
        assert item["/Type"] == "/StructElem" and item.raw_get("/P") == parent.indirect_reference
        role = item["/S"]
        if role in ("/Document", "/Table", "/TR"):
            return role, [visit(kid, item) for kid in item["/K"]]
        text = []
        for kid in item["/K"]:
            if kid.get_object()["/Type"] == "/StructElem":
                link, words = visit(kid, item)
                assert role == "/P" and link == "/Link"
                text.append(words)
                continue
            if kid["/Type"] == "/OBJR":
                assert role == "/Link" and kid.raw_get("/Pg") == reader.pages[0].indirect_reference
                annot, = reader.pages[0]["/Annots"]
                assert kid.raw_get("/Obj") == annot
                assert parents_by_key.pop(annot.get_object()["/StructParent"]) == ref
                continue
            assert kid["/Type"] == "/MCR"
            page = page_numbers[kid["/Pg"]["/StructParents"]]
            assert kid.raw_get("/Pg") == reader.pages[page].indirect_reference
            owner, words = marked.pop((page, kid["/MCID"]))
            assert owner == ref
            text.extend(words)
        if role == "/Figure":
            return role, item["/Alt"]
        if role == "/TH":
            assert item["/A"] == {"/O": "/Table", "/Scope": "/Column"}
        if role == "/TD" and text and text[0] == "part1":
            assert item["/A"]["/RowSpan"] == 2 and len(item["/K"]) == 20
        if text == ["Stock", "2"]:
            assert role == "/Link" and len(item["/K"]) == 3
        if text == ["two"]:
            assert len(item["/K"]) == 1
        if text == ["both"]:
            assert item["/A"]["/ColSpan"] == 2
        return role, "".join(text)

    doc, = root["/K"]
    role, children = visit(doc, root)
    assert not parents_by_key and not marked and role == "/Document"
    assert children[:10] == [
        ("/H1", "Contents"), ("/P", "Stock2"), ("/H1", "Stock"),
        ("/P", "First line"), ("/Figure", "Échantillon (A) 🚀"), ("/Figure", "Second"),
        ("/P", "Leftcontinued"), ("/P", "end"), ("/P", "Right"), ("/H2", "Orders")
    ], children
    parts = "".join(f"part{i}" for i in range(1, 21))
    assert children[10:] == [
        ("/Table", [
            ("/TR", [("/TH", "Item"), ("/TH", "Count")]),
            ("/TR", [("/TD", parts), ("/TD", "one")]),
            ("/TR", [("/TD", "two")]),
            ("/TR", [("/TD", "both")]),
            ("/TR", [("/TD", ""), ("/TD", "last")]),
            ("/TR", [("/TD", "Total"), ("/TD", "2")]),
        ]),
        ("/H3", "Done"),
    ], children


reference = render(sys.argv[1])
for path in sys.argv[2:]:
    check(path)
    assert render(path) == reference, path
