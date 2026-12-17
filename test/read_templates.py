"""Check the pages used by the template gallery with an independent reader."""

import sys
from pathlib import Path

from pypdf import PdfReader


def pages(name):
    return PdfReader(Path(sys.argv[1]) / f"{name}.pdf", strict=True).pages


cover, article = pages("journal")
assert "Alpine" in cover.extract_text()
assert "Above the lake" in article.extract_text()

invoice, = pages("invoice")
assert "Total due €2640.00" in invoice.extract_text()

resume, = pages("resume")
text = resume.extract_text()
assert text.index("EXPERIENCE") < text.index("EDUCATION") < text.index("SKILLS")

certificate, = pages("certificate")
assert certificate.mediabox.width > certificate.mediabox.height
assert sys.argv[2] in certificate.extract_text()

ticket, = pages("pass")
assert "A-108" in ticket.extract_text()

report, = pages("financial_report")
text = report.extract_text()
assert "Q3 132 139 -7" in text
assert "Full year 589 486 103" in text
assert "€103,000" in text
