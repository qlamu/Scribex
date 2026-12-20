"""Compare both Adobe JPEG transforms with uncompressed DeviceCMYK swatches."""

import io
from pathlib import Path
import subprocess
import sys

import pikepdf
from PIL import Image

# Both 64x32 fixtures were encoded with libjpeg-turbo at quality 100, 4:4:4,
# from these 16x16 tiles in inverted CMYK (255 = no ink), using TJCS_CMYK
# and TJCS_YCCK respectively. Each tuple below gives PDF ink coverage.
INKS = [(0, 0, 0, 0), (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0),
        (0, 0, 0, 1), (0, 1, 1, 0), (1, 0, 1, 0), (1, 1, 0, 0)]


def render(data):
    ppm = subprocess.check_output(["pdftoppm", "-r", "72", "-singlefile", "-"], input=data)
    return Image.open(io.BytesIO(ppm))


# Let the same renderer convert the reference inks to its display RGB space.
# The result can vary with the installed color management profiles.
reference = pikepdf.Pdf.new()
page = reference.add_blank_page(page_size=(256, 128))
commands = []
for i, ink in enumerate(INKS):
    color = " ".join(map(str, ink))
    commands.append(f"{color} k {64 * (i % 4)} {64 - 64 * (i // 4)} 64 64 re f")
page.Contents = reference.make_stream("\n".join(commands).encode("ascii"))
buffer = io.BytesIO()
reference.save(buffer)
expected = render(buffer.getvalue())

for path in sys.argv[1:]:
    actual = render(Path(path).read_bytes())
    assert actual.size == (256, 256)
    for row, name in enumerate(["cmyk", "ycck"]):
        for i, ink in enumerate(INKS):
            x, y = 32 + 64 * (i % 4), 32 + 64 * (i // 4)
            want = expected.getpixel((x, y))
            got = actual.getpixel((x, y + row * 128))
            assert max(abs(a - b) for a, b in zip(want, got)) <= 5, (path, name, ink, want, got)
