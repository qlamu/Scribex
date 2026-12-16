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

## Next milestones

### 1.0.1 — Distribution

- Verify the Hex archive and HexDocs build, including the README banner,
  source links and bundled examples. Publish when the release is authorized.
- Document installation from Hex once available. Keep a working Git
  installation path and test both in a fresh application.
- Show how to return an inline PDF and a downloadable report from Phoenix
  while keeping Phoenix optional for consumers.

### 1.1.0 — Themes and typography

- Add document-level color palettes, spacing scales and named text styles.
  Include typography presets for headings, body text and captions.
- Define inheritance and precedence so explicit options override style
  defaults. Report unknown names and inheritance cycles clearly.
- Apply the same resolved values to measurement and drawing. Demonstrate two
  visual treatments of one invoice using the same content and layout.
  Preserve existing defaults for documents without a theme.

### 1.2.0 — Composable layouts

- Build on existing flow blocks, columns and components. Add containers,
  rows and grids with padding, alignment, backgrounds, borders and corner radii.
- Support nesting and automatic height measurement. Define how a container
  moves to the next page or splits when it exceeds a full page.
- Demonstrate a themed report with summary cards and a multi-page table.
  Check both writers for matching layout, repeating headers and page breaks.

## Later 1.x proposals

| Target | Focus | First useful outcome |
| --- | --- | --- |
| 1.3.0 | Images and SVG | Fit, crop and round images with cover and contain modes. Render a documented subset of SVG for logos and icons. |
| 1.4.0 | Native vector charts | Draw themed bar, line, area, pie and donut charts with axes, legends and labels where applicable. |
| 1.5.0 | Interactive documents | Generate fillable forms with text fields and checkboxes, annotations and file attachments. Verify behavior in independent readers. |
| 1.6.0 | Internationalization | Improve Unicode handling and font fallback. Test bidirectional layout and complex script shaping against representative multilingual documents. |
| 1.7.0 | Accessibility | Preserve reading order and semantic structure in tagged PDFs, including table headers and alternative text for images. |

## Work across releases

- Expand the gallery into a template collection with invoices, résumés,
  magazines, certificates, tickets and financial reports. Pair templates
  with cookbook recipes that explain the layout decisions.
- Add visual regression checks for representative pages alongside structural
  PDF checks. Track throughput, peak memory and output size for both writers.
- Explore an interactive playground with isolated execution and resource
  limits for user-provided examples.

## Longer-term research

Evaluate PDF/A profiles, digital signatures, encryption and advanced
typography separately. For each, identify the PDF version requirements,
compatibility trade-offs and independent validation tools before scheduling
a release.
