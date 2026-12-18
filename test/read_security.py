"""Interoperability checks on synthetic Scribex output. No production secrets."""

import os
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

import pikepdf

# Public fixtures only. Poppler receives the user password on its command line.
USER = "test-reader"
OWNER = "test-owner"
RESTRICTED = pikepdf.Permissions(
    extract=False, modify_annotation=False, modify_form=False, modify_other=False,
    modify_assembly=False, print_lowres=False, print_highres=False,
)


def render(path, *args):
    return subprocess.check_output(["pdftoppm", "-r", "48", *args, path])


def protect(source, dest, user, permissions):
    with pikepdf.open(source, attempt_recovery=False) as pdf:
        assert not pdf.is_encrypted and len(pdf.pages) == 2
        pdf.save(dest, encryption=pikepdf.Encryption(
            owner=OWNER, user=user, allow=permissions, R=6, aes=True, metadata=True
        ))
    with pikepdf.open(dest, password=user, attempt_recovery=False) as pdf:
        assert pdf.user_password_matched and not pdf.owner_password_matched
        assert (pdf.pdf_version, pdf.extension_level) == ("1.7", 8)
        assert (pdf.encryption.V, pdf.encryption.R, pdf.encryption.bits) == (5, 6, 256)
        assert pdf.allow == permissions
        assert not pdf.check_pdf_syntax() and not pdf.get_warnings()


def check_password(source, dest):
    protect(source, dest, USER, pikepdf.Permissions(modify_assembly=True))
    for password in ("", "wrong"):
        try:
            with pikepdf.open(dest, password=password):
                raise AssertionError("opened without a valid password")
        except pikepdf.PasswordError:
            pass
    with pikepdf.open(dest, password=OWNER) as pdf:
        assert pdf.owner_password_matched and not pdf.user_password_matched
        assert str(pdf.docinfo.Title) == "Dispatch register"
        assert str(pdf.Root.AcroForm.Fields[0].V) == "Robin"
        assert pdf.attachments["route.txt"].get_file().read_bytes() == b"Gate seven"
    assert render(dest, "-upw", USER) == render(source)


def check_permissions(source, dest):
    protect(source, dest, "", RESTRICTED)
    info = subprocess.check_output(["pdfinfo", dest], text=True)
    assert "print:no copy:no change:no addNotes:no" in info, info
    assert render(dest) == render(source)
    # A reader can still retrieve content with the empty user password.
    with pikepdf.open(dest) as pdf:
        assert pdf.attachments["route.txt"].get_file().read_bytes() == b"Gate seven"


def check_archive(source, dest):
    # Deliberately invalid control. Retaining the PDF/A declaration is insufficient.
    protect(source, dest, "", RESTRICTED)
    if shutil.which("verapdf"):
        # veraPDF returns 1 for the deliberately noncompliant second file.
        result = subprocess.run(["verapdf", "--format", "xml", "-f", "2b", source, dest],
                                stdout=subprocess.PIPE)
        assert result.returncode in (0, 1)
        xml = result.stdout
        good, bad = ET.fromstring(xml).findall(".//validationReport")
        assert good.get("isCompliant") == "true", xml
        assert bad.get("isCompliant") == "false", xml
        assert bad.find(".//rule[@clause='6.1.3'][@testNumber='2'][@status='failed']") is not None, xml


root = Path(sys.argv[1])
with tempfile.TemporaryDirectory() as work:
    work = Path(work)
    for mode in ("buffered", "stream"):
        report = root / f"report-{mode}.pdf"
        check_password(report, work / "password.pdf")
        check_permissions(report, work / "permissions.pdf")
        check_archive(root / f"archive-{mode}.pdf", work / "invalid.pdf")

    if os.environ.get("SCRIBEX_TEST_SIGNATURES") == "1":
        from check_signatures import check_signatures

        check_signatures(root, work)
