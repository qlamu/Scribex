# Scribex roadmap

Scribex should make a one-page invoice easy to write and a large report
practical to stream. Keep the 1.x API stable, consume row sources once and
generate PDFs in pure Elixir with zero runtime dependencies.

**Direct streaming is the next proposed feature.** Once a client has
received the first bytes, a corrupt image on a later page can leave it
with an incomplete PDF. Start by testing how both writers handle failures
across page boundaries, then build the streaming API.

These are proposals, with no release dates or version numbers assigned.
See the [changelog](CHANGELOG.md) for what shipped through 1.14.0, the
[gallery](https://qlamu.github.io/Scribex/#examples) and [cookbook](COOKBOOK.md)
for working examples, and [AGENTS.md](AGENTS.md) for verification guidelines.

## Next

### 1. Test malformed inputs and combinations of writer options

- Extend the existing [PNG](test/png_test.exs), [SVG](test/svg_test.exs) and
  [OpenType](test/open_type_test.exs) cases with a small, reproducible corpus
  covering JPEG and TrueType too. Truncate fixtures, corrupt lengths and
  offsets, and vary dimensions and nesting around the supported limits.
  Rejected inputs should raise an actionable `ArgumentError` without
  excessive allocation. Keep the smallest example of each failure.
- Generate small multi-page reports for both writers. Cover ordinary and
  tagged output, [PDF/A-2b](README.md#archival-pdfs) with and without tags,
  and [PDF/UA-1](README.md#accessible-forms). Vary OpenType shaping and page
  breaks. Check that incompatible profiles still fail and that a bad input
  after a page flush leaves the original destination intact.
- Run [libqpdf checks](test/check_pdfs.py) on successful files. Compare text,
  reading order and representative rendered pages across writers. Use
  veraPDF for profile fixtures. Start with fixed cases in CI and add
  seeded generation with StreamData as a test-only dependency if useful.

### 2. Stream directly to Phoenix and object storage

The [Phoenix example](README.md#serving-pdfs-with-phoenix) serves a finished
file. For large downloads, prototype a synchronous callback that accepts
iodata and returns updated state, such as a Plug connection. This fits the
[writer's page flushes](lib/scribex/writer.ex) and lets a slow client pause
generation. Compare a lazy `Enumerable` against the same tests before
settling on a public API.

- Send page data before consuming the last row. Stop on disconnect or sink
  failure, release the row source and avoid queuing completed pages.
  For object storage, test completing and aborting a multipart upload.
- Preserve the check against reusing an old document after a flush without
  relying on file position. Test page totals, forward links, tagged content
  and a failure during finalization. Validate the reassembled PDF.
- Provide a `Plug.Conn.chunk/2` example and document partial responses.
  Bytes already sent cannot be recalled. Keep [`write_stream!/3`](README.md#large-reports)
  for callers who need the destination preserved on failure.

## After direct streaming

### Archival invoices

1. Prototype opt-in `pdfa: :a3b` using the existing output intent, XMP and
   attachment support. Add document-level [associated files](https://pdfa.org/files-inside-pdf)
   with MIME types and explicit relationships. Keep the current PDF/A-2b
   restrictions. Check both writers' output with veraPDF and extract the
   original attachment byte for byte.
2. Build one [Factur-X / ZUGFeRD](https://fnfe-mpe.org/factur-x/) example
   for a named version and profile using caller-supplied invoice XML.
   Check the filename, relationship and XMP against that profile. Validate
   the XML with its schema and Schematron rules in tests, and compare the
   invoice number, currency and totals with the visible invoice. Keep XML
   generation and business-rule validation outside the PDF writer.

### Accessible forms

Extend the [reading room pass](examples/accessible.exs) with multiline
text first, then radio groups and select fields. For each control, verify
labels, tab order and printed appearance in both writers' output. Edit,
save and reopen each form to check its values.
Extend the [PDF.js check](test/check_accessibility.mjs) beyond
Chromium to Firefox and Safari. Pair automated PDF/UA-1 checks with feedback
from people using native screen readers.

## Longer-term design work

- **Images.** Test opt-in EXIF orientation with [fitting and cropping](README.md#fitting-and-cropping-images),
  including mirrored photos. Evaluate CMYK JPEGs separately with Adobe
  APP14 fixtures and color checks before allowing them in archival output.
- **SVG.** Extend the [supported subset](README.md#supported-svg-subset)
  with dashed strokes, then local definitions for clipping and gradients.
  Bound reference expansion, reject cycles and keep external resources
  disabled.
- **Text layout.** Try language-specific hyphenation with licensed patterns.
  Keep measurement, wrapping and rendering consistent in paragraphs, tables
  and columns. Expand bidirectional layout and the [OpenType prototype](README.md#opentype-shaping-prototype)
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
