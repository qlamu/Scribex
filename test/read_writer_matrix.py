"""Compare the same report across both writers, page break modes and profiles."""

import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

from pypdf import PdfReader


def reading_order(reader):
    document, = reader.root_object["/StructTreeRoot"]["/K"]
    pages = {page.indirect_reference: i for i, page in enumerate(reader.pages)}
    order = []
    for ref in document.get_object()["/K"]:
        item = ref.get_object()
        for kid in item["/K"]:
            assert kid["/Type"] == "/MCR"
            order.append((item["/S"], pages[kid.raw_get("/Pg")], kid["/MCID"]))
    return order


def check(path, profile):
    reader = PdfReader(path, strict=True)
    assert len(reader.pages) == 2, path
    text = [page.extract_text().splitlines() for page in reader.pages]
    assert text == [["First sample", "क्षि", "1 / 2"], ["Second sample", "शक्ति", "2 / 2"]], (path, text)
    tagged = profile in ("tagged", "tagged_archive", "accessible")
    assert ("/StructTreeRoot" in reader.root_object) == tagged, path
    if tagged:
        marked = [
            (args[0], i, args[1]["/MCID"])
            for i, page in enumerate(reader.pages)
            for args, op in page.get_contents().operations if op == b"BDC"
        ]
        assert marked == [("/H1", 0, 0), ("/P", 0, 1), ("/H2", 1, 0), ("/P", 1, 1)], path
        assert reading_order(reader) == marked, path
    return subprocess.check_output(["pdftoppm", "-r", "72", path])


directory = Path(sys.argv[1])
pixels = {}
profiles = {"2b": [], "ua1": []}
reports = sorted(directory.glob("*.pdf"))
assert len(reports) == 40, reports
for path in reports:
    profile, shaping, _, _ = path.stem.split("-")
    rendered = check(path, profile)
    assert rendered == pixels.setdefault(shaping, rendered), path
    if profile in ("archive", "tagged_archive"):
        profiles["2b"].append(path)
    elif profile == "accessible":
        profiles["ua1"].append(path)

assert pixels["basic"] != pixels["opentype"]
if shutil.which("verapdf"):
    for flavour, paths in profiles.items():
        report = subprocess.check_output(["verapdf", "--format", "xml", "-f", flavour, *paths])
        results = ET.fromstring(report).findall(".//validationReport")
        assert len(results) == len(paths) and all(r.get("isCompliant") == "true" for r in results), report.decode()
