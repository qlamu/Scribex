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
shaping to hand-ordered reference lines. Broader Unicode bidi coverage,
OpenType substitution and mark positioning remain future work.

1.7.0 adds [tagged PDFs](README.md#tagged-pdfs) with logical reading order,
headings, table headers, spans and alternative text in both writers.
The [medieval trail guide](examples/tagged.exs) includes a described route map.
Annotation tagging and PDF/UA conformance remain future work.

1.8.0 adds a [template cookbook](COOKBOOK.md) pairing six gallery
templates with recipes for invoices, résumés, magazines, certificates,
tickets and financial reports.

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

## Longer-term research

Evaluate PDF/A profiles, digital signatures, encryption and advanced
typography separately. For each, identify the PDF version requirements,
compatibility trade-offs and independent validation tools before scheduling
a release.
