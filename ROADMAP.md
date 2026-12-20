# Scribex roadmap

Scribex should make a one-page invoice easy to write and a large report
practical to stream. Keep the 1.x API stable, consume row sources once and
generate PDFs in pure Elixir with zero runtime dependencies.

Scribex 1.15.0 adds direct streaming. See the
[Phoenix action](README.md#stream-a-download-while-building-it) and
[multipart upload example](README.md#multipart-uploads-to-object-storage).
The synchronous callback keeps the builder in the calling process and
lets the client pause generation at each page.

This release also supports [archival invoices](README.md#archival-invoices)
with PDF/A-3b associated files and a Factur-X 1.09 MINIMUM example.

The [reading room pass](examples/accessible.exs) now includes multiline
text, radio buttons and a dropdown. The reader suite checks both writers'
labels, tab order, printed appearances and saved edits. The [PDF.js check](test/check_accessibility.mjs)
supports Chrome, Firefox, WebKit and an optional Safari WebDriver session.

JPEG and PNG placements now support [opt-in EXIF orientation](README.md#fitting-and-cropping-images).
The reader suite checks all eight orientations, including reflected crops
and transparent PNGs, in both writers.

The proposals below have no release dates or version numbers assigned.
See the [changelog](CHANGELOG.md) for what shipped through 1.15.0, the
[gallery](https://qlamu.github.io/Scribex/#examples) and [cookbook](COOKBOOK.md)
for working examples, and [AGENTS.md](AGENTS.md) for verification guidelines.

## Next

### Accessible forms in native readers

The [keyboard checks](README.md#accessible-forms) now generate both passes
with `--both` and record simulated reading order, forward and reverse
navigation and saved-value checks alongside PDF/UA-1 results.

Both writers passed in Safari 27.2 on macOS 27.2.1 using PDF.js 6.5.438
and Guidepup's virtual screen reader 0.33.0. Tab skipped the library hours
link after the storage note. Option+Tab reached it in both PDFs.

The remaining step is to collect feedback from people using native screen
readers. Use the [worksheet](test/native_reader.md) copied beside each pair
of PDFs to record reader, viewer and OS versions and any missed labels,
values or navigation steps. Keep these observations separate from simulated
speech.

## Longer-term design work

- **Images.** Both writers now support [Adobe CMYK and YCCK JPEGs](README.md#fitting-and-cropping-images)
  outside PDF/A. The [reader check](test/read_cmyk.py) compares both APP14
  transforms with eight DeviceCMYK reference colors. In tests with the
  current sRGB output intent, veraPDF rejected DeviceCMYK in PDF/A-2b and
  PDF/A-3b. Evaluate ICC-based CMYK color spaces before enabling archival use.
- **SVG.** The [Tidepool example](examples/svg.exs) now combines dashed
  strokes with [local clips and gradients](README.md#clipping-paths-and-gradient-fills).
  Both fills and strokes support varying opacity between stops.
  The [reader check](test/read_svg_gradients.py) verifies blending over
  different backgrounds, including inside reusable components.
- **Text layout.** [US English hyphenation](README.md#hyphenation) now uses
  licensed patterns and exceptions for paragraphs, tables and columns.
  The [example](examples/hyphenation.exs) compares line counts and wrapping.
  Check licenses and word boundaries before adding more languages.
  Expand bidirectional layout and the [OpenType prototype](README.md#opentype-shaping-prototype)
  with HarfBuzz fixtures for more substitutions, positioning and complex
  clusters. Check Unicode extraction and line breaks. Evaluate CFF outlines
  and variable TrueType fonts separately from shaping.
- **Document security.** Keep encryption and signing [external](README.md#document-security).
  A native design would need to protect secrets, encrypt strings and streams
  before flushing, and reserve and verify signatures before replacing a
  destination. Keep the [interoperability tests](test/security_test.exs).

## Work across releases

### Measure writer costs before changing the format

The [10,000-row benchmark](bench/large_table.exs) includes page totals.
A local 1.14.0 comparison produced 358 pages with identical decoded page
commands across writers in each case.

| Page numbers | Buffered bytes | Streamed bytes | Difference |
| --- | ---: | ---: | ---: |
| Off | 573,199 | 573,199 | 0% |
| Page {page} of {total} | 589,539 | 642,663 | +9.01% |

The streaming writer adds a second content stream per numbered page once
the total is known. This lets it release the page body early. Measure that
cost separately from shared resources when evaluating size reductions.

- Profile peak memory in the buffered writer, especially where page commands
  and compressed output coexist. Compare both writers on the same input.
- Use repeated [CI benchmarks](bench/compare.py) on comparable hardware and
  Elixir/OTP versions to establish normal variation in throughput, peak RSS
  and file size. Report regressions before making thresholds block merges.
- Consider opt-in PDF 1.5 object and cross-reference streams only if measured
  savings justify the complexity. Preserve ordinary PDF 1.4 output by default
  and verify reader compatibility and streaming memory use.

### Maintenance and playgrounds

- Add internal typespecs at writer, layout and table boundaries. Trial
  Dialyzer in development. Split serialization and resource handling out of
  the writer as the streaming work exposes reusable pieces.
- Improve the [local](playground/README.md) and [browser](website/README.md#webassembly-playground)
  editors with highlighting, completion and debounced previews. Keep manual
  rendering and isolated runs. Measure cold and warm starts in Chromium,
  Firefox and Safari before caching runtime assets.
- Explore more editable templates, dark mode and optional shareable URLs.
  Keep drafts local by default and explain what a shared link contains.
