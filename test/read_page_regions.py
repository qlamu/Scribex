import sys

from pypdf import PdfReader

for path in sys.argv[1:]:
    reader = PdfReader(path, strict=True)
    assert len(reader.pages) == 3
    for index, page in enumerate(reader.pages):
        first = 3 * index + 1
        rows = [f"ID-{n}" for n in range(first, min(first + 3, 9))]
        expected = ["Report", "Shipment", *rows, "AΑ", f"{index + 1} / 3"]
        lines = page.extract_text().splitlines()
        assert lines == expected, (path, lines)

        forms = page["/Resources"]["/XObject"]
        assert forms["/PageHeader"]["/BBox"] == [20, 104, 180, 124]
        assert forms["/PageFooter"]["/BBox"] == [20, 20, 180, 44]
        assert forms["/PageHeader"]["/Resources"]["/XObject"]["/Im1"]["/Subtype"] == "/Image"

        # Body and page-number baselines are in page space, measured from the bottom.
        ys = [args[1] for args, op in page.get_contents().operations if op == b"Td"]
        assert ys[:-1] == [92.5 - 15 * i for i in range(len(rows) + 1)], ys
        assert ys[-1] < 20
