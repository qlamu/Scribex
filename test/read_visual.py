"""Compare complete pages to reviewed PNGs, including changes shared by both writers."""

import io
from pathlib import Path
import subprocess
import sys

from PIL import Image, ImageChops
from pypdf import PdfReader


REFERENCES = Path(__file__).parent / "fixtures" / "visual"


def render(path, number):
    # Average 4x4 samples per point to reduce differences in edge antialiasing.
    ppm = subprocess.check_output([
        "pdftoppm", "-r", "288", "-f", str(number), "-singlefile", path
    ])
    with Image.open(io.BytesIO(ppm)) as image:
        return image.reduce(4)


def check(path):
    pages = PdfReader(path, strict=True).pages
    if len(pages) != 2:
        yield f"{path}: expected two pages, got {len(pages)}"
        return
    for number, page in enumerate(pages, 1):
        reference = REFERENCES / f"report-{number}.png"
        actual = path.with_name(f"{path.stem}-{number}.png")
        if (page.mediabox.width, page.mediabox.height) != (360, 360):
            yield f"{path} page {number}: unexpected page box {page.mediabox}"
            continue
        image = render(path, number)
        image.save(actual)
        if not reference.exists():
            yield f"Missing {reference}, inspect {actual}"
            continue
        with Image.open(reference) as expected:
            if image.size != expected.size:
                yield f"{actual}: expected {expected.size}, got {image.size}"
                continue
            delta = ImageChops.difference(image, expected)
        red, green, blue = delta.split()
        largest = ImageChops.lighter(red, ImageChops.lighter(green, blue))
        # Catch both a displaced label and a subtle change across a large fill.
        histogram = largest.histogram()
        strong, visible = sum(histogram[49:]), sum(histogram[9:])
        if strong > 25 or visible > 0.04 * image.width * image.height:
            diff = actual.with_suffix(".diff.png")
            delta.point(lambda value: value * 4).save(diff)
            yield (f"{actual} differs from {reference}: {strong} pixels over 48, "
                   f"{visible} over 8 in at least one channel. See {diff}")


if len(sys.argv) != 3:
    sys.exit("usage: python3 test/read_visual.py BUFFERED.pdf STREAM.pdf")
errors = [error for path in sys.argv[1:] for error in check(Path(path))]
if errors:
    sys.exit("\n".join(errors))
