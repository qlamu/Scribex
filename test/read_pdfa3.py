"""Check PDF/A-3b associations and the Factur-X 1.09 MINIMUM example offline."""

import shutil
import subprocess
import sys
from importlib.resources import files
from pathlib import Path

from lxml import etree
from pypdf import PdfReader
from saxonche import PySaxonProcessor


FX = "urn:factur-x:pdfa:CrossIndustryDocument:invoice:1p0#"
NS = {
    "fx": FX,
    "id": "http://www.aiim.org/pdfa/ns/id/",
    "schema": "http://www.aiim.org/pdfa/ns/schema#",
    "prop": "http://www.aiim.org/pdfa/ns/property#",
    "rdf": "http://www.w3.org/1999/02/22-rdf-syntax-ns#",
}


def validate_xml(data):
    # Load the local schema, compiled Schematron and adjacent code lists.
    rules = files("facturx") / "xsd_and_schematron" / "facturx-minimum"
    xml = etree.fromstring(data)
    etree.XMLSchema(file=str(rules / "Factur-X_MINIMUM.xsd")).assertValid(xml)
    with PySaxonProcessor(license=False) as saxon:
        transform = saxon.new_xslt30_processor().compile_stylesheet(
            stylesheet_file=str(rules / "Factur-X_1.09_MINIMUM.xsl")
        )

        def failures(source):
            node = saxon.parse_xml(xml_text=source.decode("utf-8"))
            result = transform.transform_to_string(xdm_node=node)
            report = etree.fromstring(result.encode())
            return ["".join(e.itertext()) for e in report.findall(".//{*}failed-assert")]

        errors = failures(data)
        assert not errors, errors
        # A schema-compatible unknown currency must trigger the code list rules.
        assert failures(data.replace(b"EUR", b"ZZZ"))
    return xml


def check_invoice(reader, xmp, data):
    expected = {
        "DocumentType": "INVOICE", "DocumentFileName": "factur-x.xml",
        "Version": "1.0", "ConformanceLevel": "MINIMUM",
    }
    for key, value in expected.items():
        assert xmp.findtext(f".//fx:{key}", namespaces=NS) == value
    assert xmp.findtext(".//schema:namespaceURI", namespaces=NS) == FX
    assert xmp.findtext(".//schema:prefix", namespaces=NS) == "fx"
    props = xmp.findall(".//schema:property/rdf:Seq/rdf:li", NS)
    assert {p.findtext("prop:name", namespaces=NS) for p in props} == set(expected)
    for prop in props:
        assert prop.findtext("prop:valueType", namespaces=NS) == "Text"
        assert prop.findtext("prop:category", namespaces=NS) == "external"

    assert data == (Path(__file__).parents[1] / "examples/factur-x.xml").read_bytes()
    xml = etree.fromstring(data)
    assert xml.findtext(".//{*}GuidelineSpecifiedDocumentContextParameter/{*}ID") == "urn:factur-x.eu:1p0:minimum"
    page, = reader.pages
    lines = page.extract_text().splitlines()
    assert xml.findtext(".//{*}ExchangedDocument/{*}ID") in lines
    currency = xml.findtext(".//{*}InvoiceCurrencyCode")
    assert xml.find(".//{*}TaxTotalAmount").get("currencyID") == currency
    for label, field in [
        ("Net total", "TaxBasisTotalAmount"), ("VAT 20%", "TaxTotalAmount"),
        ("Gross total", "GrandTotalAmount"), ("Amount due", "DuePayableAmount"),
    ]:
        amount = xml.findtext(f".//{{*}}{field}")
        assert f"{label} {currency} {amount}" in lines, lines


def check(path, invoice):
    reader = PdfReader(path, strict=True)
    root = reader.root_object
    assert reader.pdf_header == "%PDF-1.7" and "/ID" in reader.trailer
    assert root["/OutputIntents"][0]["/DestOutputProfile"]["/N"] == 3
    xmp = etree.fromstring(root["/Metadata"].get_data())
    assert xmp.findtext(".//id:part", namespaces=NS) == "3"
    assert xmp.findtext(".//id:conformance", namespaces=NS) == "B"
    names = root["/Names"]["/EmbeddedFiles"]["/Names"]
    assert names[1::2] == root["/AF"]
    assert names[::2] == (["factur-x.xml"] if invoice else ["a.txt", "z.bin"])
    for name, ref in zip(names[::2], names[1::2]):
        spec = ref.get_object()
        assert spec["/F"] == spec["/UF"] == name and spec["/Desc"]
        stream = spec["/EF"]["/F"]
        assert stream["/Type"] == "/EmbeddedFile"
        data = stream.get_data()
        assert reader.attachments[name] == [data]
        if invoice:
            assert spec["/AFRelationship"] == "/Data" and stream["/Subtype"] == "/text/xml"
            assert stream["/Params"]["/Size"] == len(data)
            assert stream["/Params"]["/ModDate"] == "D:20260914080000Z"
            check_invoice(reader, xmp, data)
        else:
            assert "details" in reader.named_destinations and len(reader.pages) == 2
            assert "/StructTreeRoot" in root and xmp.find(".//fx:Version", NS) is None
            expected = {
                "a.txt": ("/Supplement", "/text/plain", "Café".encode()),
                "z.bin": ("/Source", "/application/octet-stream", bytes([0, 255, 40, 41])),
            }
            assert (spec["/AFRelationship"], stream["/Subtype"], data) == expected[name]
    return subprocess.check_output(["pdftoppm", "-r", "60", path])


directory = Path(sys.argv[1])
paths = []
for prefix in ["", "invoice-"]:
    pair = [directory / f"{prefix}{mode}.pdf" for mode in ["buffered", "stream"]]
    paths.extend(pair)
    assert check(pair[0], bool(prefix)) == check(pair[1], bool(prefix))

validate_xml(PdfReader(paths[-1]).attachments["factur-x.xml"][0])
if shutil.which("verapdf"):
    report = subprocess.check_output(["verapdf", "--format", "xml", "-f", "3b", *paths])
    results = etree.fromstring(report).findall(".//validationReport")
    assert len(results) == len(paths) and all(r.get("isCompliant") == "true" for r in results), report.decode()
