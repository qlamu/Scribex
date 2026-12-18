"""Check archival objects independently, then validate with veraPDF when installed."""

import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

from pypdf import PdfReader


def check(path):
    reader = PdfReader(path, strict=True)
    assert reader.pdf_header == "%PDF-1.7"
    first, second = reader.trailer["/ID"]
    assert first == second and len(first.original_bytes) == 16
    catalog = reader.root_object
    metadata = catalog["/Metadata"]
    assert metadata["/Subtype"] == "/XML" and "/Filter" not in metadata
    xmp = ET.fromstring(metadata.get_data())
    ns = {"pdfaid": "http://www.aiim.org/pdfa/ns/id/", "dc": "http://purl.org/dc/elements/1.1/"}
    assert xmp.findtext(".//pdfaid:part", namespaces=ns) == "2"
    assert xmp.findtext(".//pdfaid:conformance", namespaces=ns) == "B"
    assert xmp.findtext(".//dc:title/*/*", namespaces=ns) == reader.metadata.title == "Étude & <records> 🚀"
    assert xmp.findtext(".//dc:creator/*/*", namespaces=ns) == reader.metadata.author == "A & B"
    intent, = catalog["/OutputIntents"]
    assert intent["/S"] == "/GTS_PDFA1"
    profile = intent["/DestOutputProfile"]
    assert profile["/N"] == 3
    assert profile.get_data() == (Path(__file__).parents[1] / "assets/sRGB-v2-magic.icc").read_bytes()
    assert len(reader.pages) == 3
    for page, label in zip(reader.pages, ["Contents", "Record", "Reference"]):
        assert label in page.extract_text()
        assert page.raw_get("/Resources") == reader.pages[0].raw_get("/Resources")
        for font in page["/Resources"]["/Font"].values():
            cid = font.get_object()["/DescendantFonts"][0].get_object()
            assert cid["/FontDescriptor"]["/FontFile2"].get_data()
    for page in [reader.pages[0], reader.pages[2]]:
        link, = page["/Annots"]
        assert link.get_object()["/F"] == 4

    return subprocess.check_output(["pdftoppm", "-r", "48", path])


paths = sys.argv[1:]
reference = check(paths[0])
for path in paths[1:]:
    assert check(path) == reference

if shutil.which("verapdf"):
    report = subprocess.check_output(["verapdf", "--format", "xml", "-f", "2b", *paths])
    results = ET.fromstring(report).findall(".//validationReport")
    assert len(results) == len(paths) and all(r.get("isCompliant") == "true" for r in results), report.decode()
