"""Follow every annotation in both directions, including a page with no MCIDs."""

import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

from pypdf import PdfReader, PdfWriter


def check(path):
    reader = PdfReader(path, strict=True)
    catalog = reader.root_object
    assert reader.pdf_header == "%PDF-1.7" and catalog["/Lang"] == "en"
    assert catalog["/ViewerPreferences"]["/DisplayDocTitle"].value
    xmp = ET.fromstring(catalog["/Metadata"].get_data())
    assert xmp.findtext(".//{http://www.aiim.org/pdfua/ns/id/}part") == "1"
    assert xmp.findtext(".//{http://purl.org/dc/elements/1.1/}title/*/*") == "Names & <addresses>"
    root = catalog["/StructTreeRoot"]
    nums = root["/ParentTree"]["/Nums"]
    keys = nums[::2]
    assert keys == sorted(set(keys)) and root["/ParentTreeNextKey"] == max(keys) + 1
    parents = dict(zip(keys, nums[1::2]))
    annotations = {}
    fields = []
    order = []
    for page in reader.pages:
        assert page["/Tabs"] == "/S"
        assert isinstance(parents.pop(page["/StructParents"]), list)
        for ref in page["/Annots"]:
            obj = ref.get_object()
            if obj["/Subtype"] == "/Widget":
                fields.append(ref)
            annotations[ref.idnum] = page.indirect_reference
            order.append(ref)

    form = catalog["/AcroForm"]
    roots = form["/Fields"]
    group = roots[5].get_object()
    assert fields == [*roots[:5], *group["/Kids"], roots[6]]
    assert group["/TU"] == "Visit time" and group["/Ff"] == 49152
    for ref, key in zip(group["/Kids"], ["/AM", "/PM"], strict=True):
        widget = ref.get_object()
        assert widget.raw_get("/Parent") == roots[5]
        assert set(widget["/AP"]["/N"]) == {"/Off", key}
        assert widget["/AS"] == (key if key == "/AM" else "/Off")
    assert all(ref.get_object()["/F"] & 4 for ref in fields)
    assert [ref.get_object()["/TU"] for ref in fields] == [
        "Full name", "Email a copy", "City", "Send by post", "Access requests",
        "Visit time — Morning", "Visit time — Afternoon", "Reading room"
    ]
    assert form["/DR"]["/Font"]["/Helv"]["/ToUnicode"].get_data()
    assert reader.get_fields()["name"]["/V"] == "André"
    access, room = roots[4].get_object(), roots[6].get_object()
    assert access["/Ff"] == 4096 and access["/V"] == "Quiet seat\nNear the door"
    assert room["/Ff"] == 131072 and room["/Opt"] == ["Main hall", "Café", "Quiet room"]
    assert room["/V"] == "Café" and group["/V"] == "/AM"
    for field in [access, group, room]:
        assert field["/V"] == field["/DV"]

    visited = []

    def walk(ref):
        item = ref.get_object()
        role = item["/S"]
        for kid in item["/K"]:
            kind = kid.get_object()["/Type"]
            if kind == "/StructElem":
                assert kid.get_object().raw_get("/P") == ref
                yield from walk(kid)
            elif kind == "/MCR":
                yield role
            else:
                assert kind == "/OBJR"
                obj = kid.raw_get("/Obj")
                visited.append(obj)
                assert kid.raw_get("/Pg") == annotations.pop(obj.idnum)
                annot = obj.get_object()
                assert parents.pop(annot["/StructParent"]) == ref
                assert role == {"/Link": "/Link", "/Text": "/Annot", "/Widget": "/Form"}[annot["/Subtype"]]
                label = annot["/TU" if role == "/Form" else "/Contents"]
                assert label == item["/Alt"]
                yield label

    doc, = root["/K"]
    assert list(walk(doc)) == [
        "/H1", "/Link", "/Link", "Request", "/H1", "/P", "/Link", "the booking form",
        "/P", "Bring ID.", "/H2", "/P", "Full name", "Email a copy", "/P", "City", "Send by post",
        "Access requests", "Visit time — Morning", "Visit time — Afternoon", "Reading room"
    ]
    assert visited == order and not annotations and not parents

    writer = PdfWriter(clone_from=reader)
    changes = {"name": "Morgan", "copy": "/Off", "City": "Lyon", "post": "/Yes",
               "access": "Window seat\nGround floor", "visit": "/PM", "room": "Quiet room"}
    writer.update_page_form_field_values(None, changes, auto_regenerate=False)
    edited = Path(path).with_suffix(".filled.pdf")
    writer.write(edited)
    filled = PdfReader(edited, strict=True)
    assert {k: v["/V"] for k, v in filled.get_fields().items()} == changes
    for ref in filled.root_object["/AcroForm"]["/Fields"]:
        widget = ref.get_object()
        assert widget["/V"] == changes[widget["/T"]]
        if "/Kids" in widget:
            assert [kid.get_object()["/AS"] for kid in widget["/Kids"]] == ["/Off", "/PM"]
            continue
        appearance = widget["/AP"]["/N"]
        if widget["/FT"] == "/Btn":
            appearance = appearance[widget["/AS"]]
        assert appearance.get_data()
    prints = [printed_controls(path, False), printed_controls(edited, True)]
    assert all(a != b for a, b in zip(*prints))
    return [subprocess.check_output(["pdftoppm", "-r", "48", p]) for p in (path, edited)]


def printed_controls(path, afternoon_selected):
    # Render one point per pixel. Sample inside the borders on the controls-only page.
    ppm = subprocess.check_output(["pdftoppm", "-r", "72", "-f", "4", "-singlefile", path])
    _, size, _, pixels = ppm.split(b"\n", 3)
    stride = int(size.split()[0]) * 3

    def crop(x, y, w, h):
        return b"".join(pixels[row * stride + x * 3:row * stride + (x + w) * 3]
                        for row in range(y, y + h))

    first, second = crop(51, 123, 174, 12), crop(51, 136, 174, 14)
    morning, afternoon = crop(54, 206, 4, 4), crop(54, 230, 4, 4)
    room = crop(51, 263, 174, 18)
    assert all(min(text) < 100 for text in (first, second, room))
    assert (min(morning) < 100) != afternoon_selected
    assert (min(afternoon) < 100) == afternoon_selected
    return first, second, morning, afternoon, room


paths = sys.argv[1:]
original, edited = check(paths[0])
assert original != edited
for path in paths[1:]:
    assert check(path) == [original, edited]

if shutil.which("verapdf"):
    report = subprocess.check_output(["verapdf", "--format", "xml", "-f", "ua1", *paths])
    results = ET.fromstring(report).findall(".//validationReport")
    assert len(results) == len(paths) and all(r.get("isCompliant") == "true" for r in results), report.decode()
