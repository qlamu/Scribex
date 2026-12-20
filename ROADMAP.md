# Scribex roadmap

Scribex should make a one-page invoice easy to write and a large report
practical to stream. Keep the 1.x API stable, consume row sources once and
generate PDFs in pure Elixir with zero runtime dependencies.

| Track | Start here | First result |
| --- | --- | --- |
| [Engineering excellence](#engineering-excellence) | Parser tests | Reproduce malformed input failures from a seed |
| [Product features](#product-features) | Table totals | Generate an invoice from a single pass over its rows |
| [Developer experience](#developer-experience) | Layout diagnostics | Locate overflow by page and coordinates in CI |

These priorities are proposals without assigned release dates or versions.
The [changelog](CHANGELOG.md) distinguishes released features from work on
`main`. See the [gallery](https://qlamu.github.io/Scribex/#examples) and
[cookbook](COOKBOOK.md) for working examples and [AGENTS.md](AGENTS.md)
for verification guidelines.

## Engineering excellence

### Add property-based tests for parsers

Start with [PNG](test/png_test.exs) and [JPEG](test/image_test.exs), including
EXIF orientation. Generate small cases from valid samples by truncating them
at different offsets and changing lengths, dimensions and counts. Extend the
same checks to [TrueType](test/true_type_test.exs) and [SVG](test/svg_test.exs).

- Keep a fast, reproducible set in CI. Print the seed for generated cases
  and save minimal failing inputs as regression tests.
- Check the documented outcome for each case. Truncated image headers should
  raise a format-specific `ArgumentError`. Ignore malformed EXIF orientation
  metadata and preserve the stored orientation of an otherwise valid image.
- Run longer fuzzing sessions in isolation with time and memory limits.
  Keep any test dependencies out of the runtime package.

### Check pagination across all output modes

Extend the [writer matrix](test/writer_matrix_test.exs) with generated tables.
Give every body row a unique identifier. Vary page height, repeated headings,
group boundaries, split cells and totals. Test an exact fit, then add or
remove one point of available height.

- Read each output independently and check that every identifier appears
  once in order. Verify that each build enumerates its row source once.
- Compare decoded page commands across buffered and streamed PDFs, accounting
  for separate page-number streams. Check direct output against file streaming.
- Add small [visual references](test/visual_test.exs) for cases where both
  writers could share the same rendering error, starting with Arabic marks,
  hyphenated table cells across a break and clipped SVG gradients.

### Split the writer in small steps

Start with object serialization and cross-reference offsets in the
[writer](lib/scribex/writer.ex). Verify byte-for-byte output on deterministic
fixtures before moving font embedding and ToUnicode maps, then forms.
Keep the public API stable and check peak memory after each extraction.

Add internal typespecs at writer, layout and table boundaries as they change.
Trial Dialyzer in development and report findings in CI before deciding
which warnings should block merges.

### Accessible forms in native readers

The [keyboard checks](README.md#accessible-forms) generate the
[reading room pass](examples/accessible.exs) with both writers when run
with `--both`. The [PDF.js script](test/check_accessibility.mjs) records
simulated reading order, forward and reverse navigation and saved-value
checks alongside PDF/UA-1 results.

Both writers passed in Safari 27.2 on macOS 27.2.1 using PDF.js 6.5.438
and Guidepup's virtual screen reader 0.33.0. Tab skipped the library hours
link after the storage note. Option+Tab reached it in both PDFs.

The remaining step is to collect feedback from people using native screen
readers. Use the [worksheet](test/native_reader.md) copied beside each pair
of PDFs to record reader, viewer and OS versions and any missed labels,
values or navigation steps. Keep these observations separate from simulated
speech.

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

- Extend the benchmark to 100,000 and 1,000,000 rows. Compare buffered,
  file streaming and [direct streaming](README.md#direct-streaming) on
  identical inputs. Measure tagged tables separately.
- Check how a slow consumer affects memory and row consumption in the
  [Phoenix action](README.md#stream-a-download-while-building-it) and
  [multipart upload example](README.md#multipart-uploads-to-object-storage).
- Profile peak memory where page commands and compressed output coexist
  in the buffered writer. Measure the cost of building the structure tree
  and flushing shared resources at streaming finalization.
- Benchmark a shared form XObject for the repeated part of a footer. Keep
  page-specific numbers separate and check text extraction and file size.
- Use repeated [CI benchmarks](bench/compare.py) on comparable hardware and
  Elixir/OTP versions to establish normal variation in throughput, peak RSS
  and file size. Report regressions before making thresholds block merges.
- Consider opt-in PDF 1.5 object and cross-reference streams only if measured
  savings justify the complexity. Preserve ordinary PDF 1.4 output by default
  and verify reader compatibility and streaming memory use.

### Continuous integration

- Measure clean and cached build times across the Elixir/OTP matrix. Key
  caches by toolchain and lockfile. Cancel superseded pull request runs
  without interrupting [release checks](.github/workflows/release.yml).
- Compare benchmark results with recent runs on `main` for the same
  toolchain and workload. Show changes for buffered, file streaming and
  direct output in the job summary.
- Evaluate Dependabot for GitHub Actions and a shared requirements file for
  pinned Python reader tools. Keep test and release environments aligned.

### Document security

Keep encryption and signing [external](README.md#document-security).
A native design would need to protect secrets, encrypt strings and streams
before flushing, and reserve and verify signatures before replacing a
destination. Keep the [interoperability tests](test/security_test.exs).

## Product features

### Compute table totals in one pass

The [invoice](examples/invoice.exs) calculates its total up front. Let a
caller accumulate values as rows arrive and format the final result as
[footer rows](README.md#sizing-and-styling-tables). Keep arithmetic and
currency rounding under the caller's control.

Start with a grand total. Count each source row once, even during automatic
width sampling or when a row spans pages. Define how late totals wrap within
already chosen widths. Test empty input, an exact fit and a final row that
must move with its total. Keep existing static footers working unchanged.

### Business reports and invoices

- **Aggregations.** Build on grand totals with group subtotals, running
  totals and page carry-forwards. Support sum, count, average, minimum,
  maximum and custom reducers. A split row must contribute exactly once.
- **Table layout.** Align amounts on a configurable decimal separator,
  rotate long column headers and repeat footers on continuation pages.
  Keep final totals distinct from repeating labels in tagged PDFs.
- **Electronic invoices.** Extend [Factur-X](README.md#archival-invoices)
  beyond 1.09 MINIMUM one profile at a time. In the reader suite, check
  the supplied XML against the profile rules and compare printed amounts
  with the embedded data.

### Document authoring and layout

- **Automatic text fitting.** Fit a name on a [certificate](examples/certificate.exs)
  or badge by shrinking wrapped text to a caller-specified minimum size.
  Support horizontal and vertical alignment. Report when the text still
  overflows at the minimum size.
- **Lists and Markdown.** Start with native bulleted and numbered lists
  that wrap, paginate and retain their reading order. Render a documented
  Markdown subset using those lists, headings, emphasis, links,
  blockquotes, code blocks and tables. Reuse themes and tagging. Explore
  an adapter for callers who already parse Markdown.
- **Floating images.** Wrap paragraphs beside a left or right image with
  a configurable gap. Allow the next block to clear the image. Restore the
  full line width below the image and at column or page breaks.
- **Balanced columns.** Balance the last page of a continuous section
  without replaying callbacks. Bound how much content must stay in memory.
- **Master pages.** Reuse page backgrounds, headers, footers and optional
  watermarks. Allow sections to restart numbering or change the numbering
  style while links and bookmarks keep their physical destinations.
- **Long documents.** Link footnotes and endnotes to their references.
  Keep a footnote on the reference page when it fits. Generate an
  alphabetical index from marked terms and their final page numbers.

### International typography

- **Hyphenation.** Extend [US English hyphenation](README.md#hyphenation)
  to French first, then German, Spanish and Italian. Check pattern licenses,
  exceptions and word boundaries for each language. Expand the
  [example](examples/hyphenation.exs) to compare wrapping in paragraphs,
  tables and columns.
- **Latin typography.** Prioritize OpenType GPOS kerning and common
  ligatures such as `fi`, `fl`, `ffi` and `ffl`. Explore small caps,
  tabular numbers and optical margin alignment. Use the same advances
  for measurement and rendering.
- **Complex scripts.** Extend bidirectional layout and the
  [OpenType prototype](README.md#opentype-shaping-prototype) with HarfBuzz
  fixtures for Arabic marks, Devanagari clusters, substitutions and
  positioning. Check logical Unicode extraction and line breaks.
- **CJK layout.** Add line-breaking rules for Chinese, Japanese and Korean,
  including punctuation that cannot start or end a line.
- **Fonts.** Evaluate CFF outlines and variable TrueType fonts separately.
  Verify subsetting, embedding and text extraction for each format.

### Graphics, images and barcodes

- **Charts.** Extend the existing [grouped bars and area charts](README.md#native-vector-charts)
  with stacked bars and stacked areas. Add scatter plots with numeric axes
  and compact sparklines that fit inside table cells.
- **SVG.** Support transform lists and local `<use>` references alongside
  [clips and gradients](README.md#clipping-paths-and-gradient-fills).
  Bound expansion and reject cycles. Demonstrate reuse in the
  [Tidepool example](examples/svg.exs).
  Extend the [gradient checks](test/read_svg_gradients.py) to cover
  transformed clips, dashed strokes and varying opacity on reused shapes.
- **Print color.** [Adobe CMYK and YCCK JPEGs](README.md#fitting-and-cropping-images)
  work outside PDF/A. With the current sRGB output intent, veraPDF rejected
  DeviceCMYK in PDF/A-2b and PDF/A-3b. Evaluate ICC-based CMYK color spaces
  against both profiles and the [eight reference colors](test/read_cmyk.py).
- **Barcodes.** Extend [Code 128](README.md#vector-code-128-barcodes) and
  [QR Code](README.md#vector-qr-codes) support with EAN-13, UPC-A, Data Matrix
  and PDF417. Add GS1 application identifiers for compatible formats. Verify
  quiet zones and decode rendered samples with an independent reader.

## Developer experience

### Structured layout diagnostics

Build on [layout debugging](README.md#layout-debugging) with opt-in warnings
that applications and CI can consume. Start with text overflow and positioned
content outside the page. Include a stable warning code, page number, bounds
in points and a suggested fix. Let streaming callers handle warnings as each
page completes without retaining the document.

Extend checks to clipped form values, low effective image resolution,
missing descriptions on meaningful figures and possible overlaps. Distinguish
decorative artwork and intentional layering. Verify that enabling diagnostics
preserves pagination, PDF content and existing errors.

### Live previews and visual inspection

- Add syntax highlighting, completion and debounced previews to the
  [local](playground/README.md) and [browser](website/README.md#webassembly-playground)
  editors. Keep manual rendering and isolated runs. Measure cold and warm
  starts in Chromium, Firefox and Safari before caching runtime assets.
- Let users select an element in the preview to inspect its coordinates,
  dimensions and warnings. Keep inspector overlays out of the downloaded PDF.
- Offer more editable templates, dark mode and optional shareable URLs.
  Keep drafts local by default and show what a shared link contains.

### Starter templates and Mix tasks

Expand the [template collection](README.md#templates-and-cookbook) with
ready-to-edit business reports, shipping labels and newsletters. Pair each
PDF with runnable source and include it in the [template checks](test/template_test.exs).

Explore two Mix tasks. A generator such as `mix scribex.new invoice` would
create an editable invoice, report or certificate without overwriting local
work. A preview command such as `mix scribex.preview examples/invoice.exs`
would render a trusted local script and refresh the preview after edits.
