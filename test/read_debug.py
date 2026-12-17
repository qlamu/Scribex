"""Check that guides add only decoration, with identical output from both writers."""

import subprocess
import sys

from pypdf import PdfReader


def inspect(path):
    reader = PdfReader(path, strict=True)
    assert reader.root_object["/StructTreeRoot"]
    result = []
    for page in reader.pages:
        content = page.get_contents().get_data()
        result.append((page.extract_text(), content.count(b"/MCID "), content.count(b" re S Q")))
        if b" re S Q" in content:
            # One header and three rows, with two independently outlined cells per row.
            assert content.count(b"0 0.65 0.38 RG") == 8
            for guide in (b"0 0.65 0.38", b"0 0.6 0.86", b"0.86 0.12 0.46"):
                assert b"/Artifact BMC\nq " + guide + b" RG" in content
    return result


def pixels(path):
    return subprocess.check_output(["pdftoppm", "-scale-to", "540", path])


plain, buffered, streamed = sys.argv[1:]
original = inspect(plain)
guided = inspect(buffered)
assert len(guided) == 3 and guided == inspect(streamed)
assert [(text, mcids, 0) for text, mcids, _ in guided] == original
assert all(count > 8 for _, _, count in guided)
assert pixels(plain) != pixels(buffered) == pixels(streamed)
