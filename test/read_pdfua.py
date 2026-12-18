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
    assert fields == form["/Fields"]
    assert [ref.get_object()["/TU"] for ref in fields] == [
        "Full name", "Email a copy", "City", "Send by post"
    ]
    assert form["/DR"]["/Font"]["/Helv"]["/ToUnicode"].get_data()
    assert reader.get_fields()["name"]["/V"] == "André"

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
        "/P", "Bring ID.", "/H2", "/P", "Full name", "Email a copy", "/P", "City", "Send by post"
    ]
    assert visited == order and not annotations and not parents

    writer = PdfWriter(clone_from=reader)
    changes = {"name": "Morgan", "copy": "/Off", "City": "Lyon", "post": "/Yes"}
    writer.update_page_form_field_values(None, changes, auto_regenerate=False)
    edited = Path(path).with_suffix(".filled.pdf")
    writer.write(edited)
    filled = PdfReader(edited, strict=True)
    assert {k: v["/V"] for k, v in filled.get_fields().items()} == changes
    for ref in filled.root_object["/AcroForm"]["/Fields"]:
        widget = ref.get_object()
        assert widget["/V"] == changes[widget["/T"]]
        appearance = widget["/AP"]["/N"]
        if widget["/FT"] == "/Btn":
            appearance = appearance[widget["/AS"]]
        assert appearance.get_data()
    return [subprocess.check_output(["pdftoppm", "-r", "48", p]) for p in (path, edited)]


paths = sys.argv[1:]
original, edited = check(paths[0])
assert original != edited
for path in paths[1:]:
    assert check(path) == [original, edited]

if shutil.which("verapdf"):
    report = subprocess.check_output(["verapdf", "--format", "xml", "-f", "ua1", *paths])
    results = ET.fromstring(report).findall(".//validationReport")
    assert len(results) == len(paths) and all(r.get("isCompliant") == "true" for r in results), report.decode()
