# Changelog

## Unreleased

- Added opt-in US English hyphenation for paragraphs, columns and table cells.
  Set `hyphenation: "en-US"` directly or in a theme style. Both writers and
  `measure_paragraph/3` use the same break points and font metrics.
- Added linear and radial SVG gradient strokes, including dashed outlines.
  Both fills and strokes interpolate `stop-opacity` between stops and combine
  it with `fill-opacity` or `stroke-opacity` in both PDF writers.
- Added local SVG clipping paths and linear and radial gradient fills to
  `svg/5` and `svg/6`. Both writers share PDF shading resources. References
  are bounded and checked for missing definitions, type mismatches and cycles.
- Added inherited `stroke-dasharray` and `stroke-dashoffset` to SVG shapes
  and paths, with signed offsets and up to 64 unitless lengths.
- Both writers now embed 8-bit Adobe CMYK and YCCK JPEGs with `image/5`
  and `image/6`. Four-component images need a single Adobe APP14 marker
  with transform 0 or 2. PDF/A still requires conversion to sRGB first.
- Extended the optional accessibility check with `--both` to test both
  writers, including reverse tab order and simulated announcements after
  reopening saved forms. Each run includes a native screen reader worksheet
  and records browser results alongside optional veraPDF checks.

## 1.15.0

- Added `exif_orientation: true` to `image/6` for JPEG and PNG rotations
  and reflections. Fitting and cropping use the displayed dimensions.
  Existing calls keep the stored orientation.
- Added multiline text fields, radio groups and single-choice dropdowns
  with printable appearances and per-control labels. The reading room pass
  demonstrates all three in buffered and streaming PDF/UA-1 output.
- Added `pdfa: :a3b` for PDF/A-3b output and document-level associated files
  with explicit MIME types and relationships. PDF/A-2b still rejects attachments.
- Added `factur_x: :minimum` to `attach_file/4` for Factur-X metadata and a
  Factur-X 1.09 MINIMUM invoice example with caller-supplied XML. The reader
  suite checks the XML schema, Schematron rules and printed amounts.
- Added `Scribex.stream_to/4` for direct, synchronous delivery to a chunked
  Phoenix response or another iodata callback. A failed write stops generation
  and returns the reason and last successful state.
- Added `Scribex.Multipart.upload/3` for object storage. Supply callbacks to
  start, upload parts, complete and abort through your application’s client.
- Invalid TrueType table lengths, metric counts and glyph offsets now raise
  `ArgumentError` with font-specific messages. Registration catches malformed
  tables earlier. Subsetting still checks individual glyph offsets at write time.
- Fixed truncated JPEG frames that could consume the end marker as component
  data. Avoided repeated copying of JPEG marker padding and unnecessary
  allocation for malformed PNG transparency keys.

## 1.14.0

- Tagged PDFs now connect links, sticky notes, text fields and checkboxes to
  the structure tree. Wrapped links share one logical element. Form labels
  supply both tooltips and alternative text.
- Added `pdfua: :ua1` to both writers for PDF/UA-1 output, with required
  language, title and embedded fonts. Use `:form_font` to select an embedded
  TrueType font for editable text fields. Added a reading room pass example
  and optional veraPDF, keyboard and virtual screen reader checks.
- Added a document security guide and interoperability tests for external
  AES-256 encryption, viewer permissions and digital signatures on both
  writers' output. Scribex still generates unencrypted, unsigned PDFs.
- Unknown, duplicate and malformed document options now raise errors without
  echoing their values, including credentials passed to unsupported options.

## 1.12.0

- Added `pdfa: :a2b` to `Scribex.new/1` and `Scribex.write_stream!/3` for
  archival PDF 1.7 output with embedded TrueType fonts, sRGB and XMP.
  Both writers reject built-in fonts, forms, notes and attachments in this
  mode. Added a collection record example and optional veraPDF checks.
- Added `shaping: :opentype` to `Scribex.register_font/4` for a prototype of
  Arabic joining and mark placement, plus Devanagari vowel reordering,
  half forms and conjuncts. Use `direction: :auto`, `:ltr` or `:rtl` on text.
  Existing defaults are unchanged.
- Added a type specimen with two licensed Noto font subsets and regression
  tests against HarfBuzz glyph positions and advances in both writers.

## 1.10.0

- Added `:cell_style` to `Scribex.table/4` for conditional formatting before
  measurement. Cells also accept explicit `:font` and `:color` overrides.
- Added full-width `{:group, label}` rows with `:group_font` and `:group_fill`.
  Labels repeat below column headers across pages and columns.
- Added `Scribex.nested_table/3` for body cells. Both writers support one
  level of nesting, up to 1,000 inner rows including totals, repeated inner
  labels, split rows and nested PDF tags.
- Added a two-page kit inventory to the bundled examples and website gallery.

## 1.9.0

- Added `debug: true` for buffered and streaming PDFs, printable layout
  guides, red text overflow markers and dimensions in layout errors.
  Both playgrounds can toggle the guides without editing the source.
- Fixed Elixir 1.20 bitstring warnings, updated the docs-only ExDoc
  dependency and added Elixir 1.20 with OTP 29 to the test matrix.
- Added a playground with an editable poster, invoice and two-page story.
  The website prototype runs Scribex in the browser using Popcorn and
  WebAssembly, with PDF.js previews and PDF downloads. The local editor
  uses the same restricted Elixir pipelines. Both run each render in a
  fresh VM. PDF generation still has no runtime dependencies.
- Added visual regression checks for a two-page report in both writers. CI
  saves image comparisons on failure and records throughput, peak resident
  memory and PDF size for the same 10,000-row table in each writer.

## 1.8.0

- Added a [template cookbook](COOKBOOK.md) and gallery downloads. New scripts
  generate a tagged résumé, a personalized certificate and a financial report.
  The magazine and conference ticket moved from `website/samples` to `examples`
  alongside the studio invoice. The ticket QR code now encodes the event and seat.

## 1.7.0

- Added `tagged: true` and optional `:lang` to both writers. Tagged files use
  PDF 1.5 and preserve logical reading order across columns and page breaks.
  Untagged output defaults to PDF 1.4.
- Added text roles with `:tag`, automatic table structure with column headers
  and spans, and per-placement `:alt` descriptions for images and other figures.
  Repeated headers, page numbers and decorative drawings are artifacts.
- Added a medieval trail guide to the package and website gallery, with a
  described SVG map and the licensed Pirata One font. Reader tests check
  structure links and compare tagged pages with untagged renderings.

## 1.6.0

- Improved font fallback, wrapping and character spacing for graphemes with
  multiple characters. A font covering the whole grapheme is preferred.
  This can change line breaks for text with combining marks.
- Added opt-in `:direction` modes `:auto`, `:ltr` and `:rtl` for mixed text,
  including Hebrew and basic Arabic with contextual forms and lam-alef
  ligatures. The default remains `:logical`. Both writers preserve source
  letters in Unicode mappings. Page numbers now also accept `:fallback`.
- Bundled a multilingual departures board and licensed DejaVu Sans subset.
  Added reader checks for shaping, text extraction and visual order.

## 1.5.0

- Added `Scribex.text_field/5` and `Scribex.checkbox/5` for editable AcroForm
  fields with initial values, tooltips and printable appearances in both writers.
- Added `Scribex.note/5` for sticky notes and `Scribex.attach_file/4` for
  document attachments that coexist with named destinations and links.
- Bundled a fillable workshop registration form with an attached timetable.
  Reader tests edit and reopen fields, render both states and extract files.

## 1.4.0

- Added `Scribex.chart/6` for native vector bar, line, area, pie and donut
  charts in both writers. Charts support theme colors and text styles,
  automatic scales, category labels, slice percentages and wrapping legends.
- Added a half-year report with all five chart types to the package and
  example gallery.

## 1.3.0

- Added `Scribex.image/6` for proportional JPEG and PNG fitting with
  `:contain` and `:cover`, horizontal and vertical alignment, and rounded
  corners. Both writers reuse the original image across crops. Existing
  `image/5` calls retain their width-based sizing.
- Added `Scribex.svg/5` and `Scribex.svg/6` for SVG logos and icons drawn as
  PDF vectors. The supported subset includes shapes, groups, paths with
  Bézier curves, simple transforms, solid paints and theme colors through
  `currentColor`. Unsupported SVG features raise `ArgumentError`.
- Bundled image cropping and SVG logo examples with the package and gallery.

## 1.2.0

- Added `Scribex.container/3`, `Scribex.row/3` and `Scribex.grid/4` with
  automatic height measurement, nesting, padding, alignment, backgrounds,
  borders and rounded corners. Layouts support theme colors and spacing.
- Short containers and rows move intact. Taller ones repeat their frames
  across pages. Each callback runs once, including with streamed tables.
- Added a themed sales report with summary cards, repeating headers and
  matching buffered and streaming examples.

## 1.1.0

- Added optional document themes with named colors, spacing and text styles.
  Use the heading, body and caption presets or inherit from another style.
  Explicit options override the selected style in both measurement and drawing.
- Added `Scribex.color/2` and `Scribex.spacing/2` for custom drawing and layout.
  Existing documents retain their defaults.
- Bundled one invoice layout with Studio and Print themes and added both
  previews to the example gallery.

## 1.0.1

- Included the README banner in the Hex archive and API reference. Added
  checks for the banner and versioned source links alongside the bundled examples.
- Documented Git and Hex installation, inline PDF previews and
  file downloads in Phoenix. The public API and runtime dependencies are unchanged.

## 1.0.0

The first stable API for generating PDFs with Scribex. Applications using the
documented 0.9.0 API can upgrade without changing their calls.

- Defined the public API and compatibility policy for the 1.x series.
- Added types for table columns, cells and clipping shapes. Completed the
  function specifications and added executable examples.
- Grouped the API reference by task and included the README as a guide.
- Added MIT licensing, Hex package metadata and release checks. Documentation
  tools are isolated from the library and its consumers.

## 0.9.0

Added mixed page sizes, orientation and margin changes, first-page header and
footer overrides, and customizable page numbers. Added structural checks and
large-table benchmarks for both writers.

## 0.8.0

Added TrueType subsetting, ordered fallback fonts, kerning, character spacing,
justification, underlining, strikethrough, superscripts and subscripts.

## 0.7.0

Added continuous and independent columns and reusable drawing components.

## 0.6.0

Added destinations, internal links, hierarchical bookmarks and generated
tables of contents.

## 0.5.0

Added transforms, clipping, opacity, rounded rectangles, ellipses and gradients.

## 0.4.0

Added paragraph measurement, pagination controls, grouped content and table
features including proportional widths, merged cells and totals.

## Earlier development

Introduced streaming output, repeating page
regions, vector paths, styled text, links and transparent PNG images.
