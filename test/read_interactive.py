"""Fill and reopen both writers' forms, then compare actual Poppler output."""

import subprocess
import sys
from pathlib import Path

import pikepdf
from pypdf import PdfReader, PdfWriter

original = {"buyer": "André (A)", "copy": "/Yes", "gift": "/Off", "city": ""}
edited = {"buyer": "Morgan", "copy": "/Off", "gift": "/Yes", "city": "Lyon"}
files = {"a.txt": "Café".encode(), "z.bin": bytes([0, 255, 40, 41, 10])}
reference = {}


def verify(path, expected):
    reader = PdfReader(path, strict=True)
    fields = reader.get_fields()
    assert {key: field["/V"] for key, field in fields.items()} == expected
    assert len(reader.pages) == 4
    form = reader.root_object["/AcroForm"]
    assert form["/DR"]["/Font"]["/Helv"]["/BaseFont"] == "/Helvetica"
    assert "/NeedAppearances" not in form or not form["/NeedAppearances"].value
    assert list(reader.attachments) == list(files)
    for name, content in files.items():
        assert reader.attachments[name] == [content]
    assert reader.get_destination_page_number(reader.named_destinations["next"]) == 2

    widgets = {}
    for page in reader.pages:
        for obj in page["/Annots"]:
            item = obj.get_object()
            if item["/Subtype"] == "/Widget":
                widgets[item["/T"]] = item
            elif item["/Subtype"] == "/Text":
                assert item["/Contents"] == "Adresse\n東京"
                assert item["/T"] == "Détail"
    assert [a.get_object()["/Subtype"] for a in reader.pages[1]["/Annots"]] == [
        "/Link", "/Widget", "/Widget", "/Text"
    ]
    assert [obj.idnum for obj in form["/Fields"]] == [
        widget.indirect_reference.idnum for widget in widgets.values()
    ]
    assert list(widgets) == list(expected)
    assert widgets["buyer"]["/TU"] == "Nom complet"
    assert widgets["gift"]["/Rect"] == [20, 188, 40, 208]
    assert widgets["city"]["/Rect"] == [20, 122, 280, 150]
    for name, widget in widgets.items():
        assert widget["/V"] == expected[name]
        assert widget["/DV"] == original[name]
        appearance = widget["/AP"]["/N"]
        if widget["/FT"] == "/Btn":
            assert widget["/AS"] == expected[name]
            assert set(appearance) == {"/Off", "/Yes"}
            appearance = appearance[expected[name]]
        assert appearance.get_data()

    with pikepdf.open(path, attempt_recovery=False) as pdf:
        assert bytes(pdf.attachments["a.txt"].get_file().read_bytes()) == files["a.txt"]
        assert pdf.attachments["a.txt"].get_file().mime_type == "text/plain"

    prefix = path.with_suffix("")
    subprocess.run(["pdftoppm", "-r", "72", path, prefix], check=True)
    for page, name, x, y, width, height in [
        (2, "buyer", 20, 50, 180, 24), (2, "copy", 20, 90, 20, 20),
        (3, "gift", 20, 32, 20, 20), (4, "city", 20, 30, 260, 28)
    ]:
        _, size, _, pixels = Path(f"{prefix}-{page}.ppm").read_bytes().split(b"\n", 3)
        stride = int(size.split()[0]) * 3
        interior = b"".join(
            pixels[row * stride + 3 * (x + 3):row * stride + 3 * (x + width - 3)]
            for row in range(y + 3, y + height - 3)
        )
        assert (min(interior) < 100) == (expected[name] not in ("", "/Off")), name
        key = (name, expected[name])
        assert interior == reference.setdefault(key, interior)
    return reader


for filename in sys.argv[1:]:
    source = Path(filename)
    reader = verify(source, original)
    writer = PdfWriter(clone_from=reader)
    writer.update_page_form_field_values(None, edited, auto_regenerate=False)
    filled = source.with_suffix(".filled.pdf")
    writer.write(filled)
    verify(filled, edited)
