"""Regenerate opentype.tsv with uharfbuzz 0.57.0 (HarfBuzz 15.0.0).

Run from the repository root with the bundled static fonts. No shaping
library is needed to run the tests. Columns after the text give the glyph
ID, x advance, x offset and y offset in font units, in visual order.
"""
from pathlib import Path

import uharfbuzz as hb

samples = {
    "Arabic": "ببب لَاَ بِّب بَِ بِتَ بُب مُحَمَّد باب لا سلام سَلَام لَا كِتَاب",
    "Devanagari": "कि की क्ष त्र ज्ञ क्षि शक्ति हिन्दी नमस्ते कर्म क्र प्र स्त क्त क्",
}

with Path(__file__).with_name("opentype.tsv").open("w", encoding="utf-8") as out:
    for script, words in samples.items():
        path = Path(f"examples/NotoSans{script}-subset.ttf")
        font = hb.Font(hb.Face(path.read_bytes()))
        assert font.face.upem == 1000
        for word in words.split():
            buf = hb.Buffer()
            buf.add_str(word)
            buf.guess_segment_properties()
            hb.shape(font, buf)
            row = [script, word]
            for info, pos in zip(buf.glyph_infos, buf.glyph_positions):
                row.append(f"{info.codepoint},{pos.x_advance},{pos.x_offset},{pos.y_offset}")
            print(*row, sep="\t", file=out)
