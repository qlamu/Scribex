# Scribex roadmap

Scribex aims to make document design approachable in Elixir, from a single
invoice to a streamed report with thousands of rows. The priorities for 1.x
are a stable public API, predictable memory use and zero runtime dependencies.

The [changelog](CHANGELOG.md) records releases. The milestones below are
proposals. Their order and scope can change as we test designs against real
documents. See [AGENTS.md](AGENTS.md) for implementation and verification
guidelines.

## Starting point

[1.0.0](https://github.com/qlamu/Scribex/tree/v1.0.0) established the stable
API. It covers flowing text, tables, columns, vector drawing, PNG and JPEG
images, embedded TrueType fonts, navigation, barcodes and both buffered and
streaming output. The [example gallery](https://qlamu.github.io/Scribex/#examples)
pairs generated PDFs with their Elixir source.

1.0.1 covered distribution and Phoenix integration. 1.1.0 introduced
[themes and typography](README.md#themes-and-typography-presets).
The 1.2.0 [composable layouts](README.md#containers-rows-and-grids) milestone
is implemented in this checkout. The [sales report](examples/report.exs)
combines nested summary cards and a multi-page table in both writers.

1.3.0 adds [image fitting and cropping](README.md#fitting-and-cropping-images)
and a [documented SVG subset](README.md#svg-logos-and-icons) for logos and
icons. The [image](examples/images.exs) and [SVG](examples/svg.exs) examples
show proportional fitting, rounded crops and theme colors.

1.4.0 adds [native vector charts](README.md#native-vector-charts). The
[half-year review](examples/charts.exs) combines grouped bars, lines, areas,
a pie and a donut with a shared theme, axes, legends and labels.

1.5.0 adds [interactive documents](README.md#interactive-documents). The
[registration form](examples/forms.exs) includes editable text, checkboxes,
a sticky note and an attached timetable. Independent readers check editing,
rendering and file extraction for both writers.

1.6.0 adds [grapheme-aware fallback and bidirectional layout](README.md#bidirectional-text-and-arabic-shaping).
The [departures board](examples/multilingual.exs) mixes five writing systems
with flight numbers. Reader tests compare Hebrew, mixed text and basic Arabic
shaping to hand-ordered reference lines. Broader Unicode bidi coverage
remains future work.

1.7.0 adds [tagged PDFs](README.md#tagged-pdfs) with logical reading order,
headings, table headers, spans and alternative text in both writers.
The [medieval trail guide](examples/tagged.exs) includes a described route map.
The 1.13.0 work below extends tagging to annotations.

1.8.0 adds a [template cookbook](COOKBOOK.md) pairing six gallery
templates with recipes for invoices, résumés, magazines, certificates,
tickets and financial reports.

1.9.0 adds [layout debugging](README.md#layout-debugging) to both writers
and both playgrounds. Use `debug: true` to see page margins, repeating
regions, text bounds, table cells and spacing. Red outlines flag text
overflow. Try **Debug layout** on the invoice and compare the result
with the [proof sheet](examples/debug.exs).

The Elixir 1.20 compatibility work proposed for 1.8.1 shipped with 1.9.0.
CI now checks Elixir 1.20 and OTP 29 alongside the older supported toolchains.

1.10.0 implements [advanced tables](README.md#advanced-tables) in this
checkout. The [kit inventory](examples/advanced_tables.exs) combines
conditional cell styles, repeating group headers and nested tables in a
one-pass report. Nested tables buffer up to 1,000 rows per cell.

1.12.0 includes the [advanced typography prototype](README.md#opentype-shaping-prototype)
planned for 1.11.0. The [type specimen](examples/shaping.exs)
uses OpenType features for Arabic joining and marks and Devanagari vowel
reordering and conjuncts. Tests check placement and wrap boundaries against
HarfBuzz fixtures and extract Unicode from both writers. Broader lookup
coverage, other Indic scripts and complex clusters remain future work.

1.12.0 also adds [archival documents](README.md#archival-pdfs).
Both writers target PDF/A-2b with PDF 1.7,
embedded TrueType fonts, an sRGB output intent and XMP metadata. The
[collection record](examples/archive.exs) and multi-page reader samples
passed veraPDF 1.30.4. Archival mode excludes forms, notes and attachments.

1.13.0 [accessibility](README.md#accessible-forms-and-pdfua-1) is implemented
in this checkout. Tagged PDFs include links, notes and labeled form controls.
Both writers can target PDF/UA-1. The [reading room pass](examples/accessible.exs)
and multi-page samples passed veraPDF 1.30.4. The optional PDF.js test checks
reading order with a virtual screen reader and exercises keyboard navigation.
Testing with native screen readers and their users remains open.

The 1.14.0 [document security investigation](README.md#document-security)
tests AES-256 encryption, viewer permissions and incremental signing on
[both writers' output](test/security_test.exs). Even permissions alone
introduce an encryption dictionary that fails PDF/A-2b. Signing can reuse
the finished file without replaying streamed rows. Keep these steps external
for now. A native design would need to encrypt strings and compressed streams
before the first flush, keep secrets out of document values and handle
signature reservation and verification before replacing the destination.

## Work across releases

- Implemented in this checkout. The [visual regression test](test/visual_test.exs)
  compares both writers with reviewed report pages alongside structural PDF
  checks. The [benchmark](bench/compare.py) records throughput, peak resident
  memory and output size for each writer in CI.
- Implemented in this checkout. The [local playground](playground/README.md)
  and [website prototype](website/README.md#webassembly-playground) share
  three editable examples and a restricted set of Scribex calls. The website
  runs a fresh Popcorn WebAssembly VM in the browser for each render, with
  limits on input, memory, time and output.
- Improve the playground editor with syntax highlighting, completion and
  debounced previews. Keep manual rendering available for slower devices.
- Explore more editable templates, optional shareable URLs and dark mode.
  Keep drafts local by default and explain what a shared link contains.
- Test Firefox and Safari alongside Chromium. Measure cold and warm starts
  and evaluate caching runtime assets while keeping each render isolated.
