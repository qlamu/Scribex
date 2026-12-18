"""Sign two small, finalized test reports with a disposable identity."""

import subprocess

import pikepdf
from pyhanko.pdf_utils.incremental_writer import IncrementalPdfFileWriter
from pyhanko.sign import signers


def check_signatures(root, work):
    key, cert = work / "key.pem", work / "cert.pem"
    subprocess.run([
        "openssl", "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes",
        "-subj", "/CN=Scribex test only", "-days", "1", "-keyout", key, "-out", cert,
    ], check=True, stderr=subprocess.PIPE)
    signer = signers.SimpleSigner.load(str(key), str(cert))
    metadata = signers.PdfSignatureMetadata(field_name="Approval", md_algorithm="sha256")

    for mode in ("buffered", "stream"):
        source, signed = root / f"report-{mode}.pdf", work / "signed.pdf"
        with source.open("rb") as src, signed.open("w+b") as out:
            signers.sign_pdf(IncrementalPdfFileWriter(src), metadata, signer=signer, output=out)

        # Only the small test verifier materializes both revisions.
        data = signed.read_bytes()
        assert data.startswith(source.read_bytes())
        with pikepdf.open(signed, attempt_recovery=False) as pdf:
            assert not pdf.check_pdf_syntax() and not pdf.get_warnings()
            assert pdf.Root.Version == "/1.7" and len(pdf.pages) == 2
            recipient, approval = pdf.Root.AcroForm.Fields
            assert str(recipient.V) == "Robin" and approval.FT == "/Sig"
            sig = approval.V
            assert sig.SubFilter == "/adbe.pkcs7.detached"
            start, end, resume, length = sig.ByteRange
            assert start == 0 and source.stat().st_size <= end < resume
            assert resume + length == len(data)
            assert data[end:resume].lower() == b"<" + bytes(sig.Contents).hex().encode() + b">"
            cms = work / "signature.der"
            cms.write_bytes(bytes(sig.Contents))

        # Verify the exact two ranges using only the ephemeral test certificate.
        content = work / "covered.bin"
        content.write_bytes(data[:end] + data[resume:])
        verify = [
            "openssl", "cms", "-verify", "-binary", "-inform", "DER", "-in", cms,
            "-content", content, "-nointern", "-certfile", cert, "-CAfile", cert,
        ]
        subprocess.run(verify, stdout=subprocess.DEVNULL, check=True)
        with content.open("r+b") as out:
            out.write(b"!")
        tampered = subprocess.run(verify, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        assert tampered.returncode != 0 and b"verification failure" in tampered.stderr.lower()
