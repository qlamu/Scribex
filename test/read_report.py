"""Check the real example's page breaks, table labels, totals and rendered layout."""

import re
import subprocess
import sys

from pypdf import PdfReader


def check(path):
    pages = PdfReader(path, strict=True).pages
    assert len(pages) == 2
    images = []
    for index, (page, days) in enumerate(zip(pages, [range(1, 16), range(16, 32)]), 1):
        text = page.extract_text()
        assert text.count("MONTHLY REPORT") == 1
        assert text.count("Date House Reserve Bags Revenue") == 1
        assert f"{index} of 2" in text
        assert [int(d) for d in re.findall(r"Oct (\d+)", text)] == list(days)
        for label in ["BAGS SOLD", "REVENUE", "DAYS OPEN"]:
            assert text.count(label) == (index == 1)
        assert ("Total 1203 778 1981 €26106" in text) == (index == 2)
        images.append(subprocess.check_output([
            "pdftoppm", "-f", str(index), "-l", str(index), "-singlefile", "-r", "90", path
        ]))
        assert images[-1].startswith(b"P6")
    return images


assert check(sys.argv[1]) == check(sys.argv[2])
