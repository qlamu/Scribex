# Scribex

Generate PDF 1.4 documents directly in Elixir. The library uses Elixir 1.15+ and Erlang/OTP, including the built-in zlib compressor. There are no Hex dependencies, native extensions, network calls, or renderer processes.

When upgrading from SimplePDF, change the Mix dependency name from `:simple_pdf` to `:scribex` and replace the `SimplePDF` module prefix with `Scribex`.

## Getting started

From the repository root, run `iex -S mix` and paste the example below. To use the library from another Mix project, add `{:scribex, path: "/path/to/checkout"}` to its dependencies, replacing the path with the directory containing this repository’s `mix.exs`.

```elixir
alias Scribex, as: PDF

doc =
  PDF.new(title: "Devis — décembre", author: "Studio", page_numbers: true)
  |> PDF.paragraph("Devis", font: :times_bold, size: 28, leading: 40)
  |> PDF.table(
    [{"Prestation", 290}, {"Montant", 140, :right}],
    [["Édition", "125,00 €"], ["Impression", "80,00 €"]]
  )

PDF.write!("devis.pdf", doc)
```

`PDF.render(doc)` returns a binary suitable for an HTTP response. `PDF.to_iodata(doc)` and `PDF.write!/2` avoid flattening the complete document into an extra binary. The document and its resources are assembled in memory. Rendering is deterministic for the same document. Set `compress: false` for inspectable content streams.

The original `PDF.render(text)` and `PDF.write!(path, text)` APIs produce A4 text in Courier with 75 columns and 50 lines per page. Blank lines, explicit form feeds, accent normalization and four-space tabs are supported.

## Layout and graphics

- `paragraph/3` flows text from the current cursor. Widths come from the selected font’s advance metrics. Options include `:width`, `:size`, `:leading`, `:font`, `:color` and `:align`. Long identifiers split at glyph boundaries. Layout raises if even a single glyph cannot fit.
- `table/4` accepts a list of columns and an enumerable of rows. A column is `{label, width}` or `{label, width, :right | :center | :left | :justify}`. Widths include padding. Headers repeat and cells wrap. A row stays together when it fits on a fresh page. An oversized row continues across as many pages as it needs. Missing and extra cells raise with the row number.
- Positioned drawing uses points measured from the top left. `text/5` uses a baseline, `rect/6` and `image/5` use the top-left corner, and `circle/5` uses a center and radius. `polygon/3` joins three or more vertices in order and closes the last edge. Use `measure/3` to obtain the advance used for text placement.
- Circles, polygons, and rectangles accept `:fill`, `:stroke`, and `:line_width`. A fill by itself paints only the interior. Add `dash: {on, off}` to any outline or to `line/6` for repeating dashes measured in points. Colors accept hex strings or `{red, green, blue}` tuples with integer channels from 0 to 255.
- `image(doc, x, y, image_bytes, width)` accepts JPEG or PNG bytes and preserves the aspect ratio. Supply pixels in display orientation. For example, `PDF.image(doc, 48, 48, File.read!("logo.png"), 96)` places a 96-point-wide logo. Reusing identical bytes across pages or in a repeating header shares one image and its transparency mask.
- PNGs can be grayscale, RGB, or indexed, including Adam7-interlaced images. Alpha channels, palette transparency, and transparent color keys blend against the underlying page. The writer compares color keys at the source precision and scales 16-bit samples to 8 bits for PDF 1.4. Animated PNGs use the default image. JPEGs retain their original 8-bit grayscale or RGB data.
- `add_page/1` forces a page break. Use `add_page/2` to change the size, orientation or margins of the next page and its continuations.

### Measuring and keeping content together

`content_width/1` returns the usable width in points. `remaining_height/1` measures from the cursor to the start of the footer or bottom margin. `measure_paragraph/3` accepts strings and styled spans and uses the same wrapping as `paragraph/3`. Its `height` counts the lines times the leading, excluding unused space at page breaks. It leaves the cursor and PDF resources untouched.

```elixir
address = "Atelier du Canal\n12 rue des Lilas\n69002 Lyon"
style = [width: 180, size: 10, leading: 14]
%{line_count: 3, height: 42} = PDF.measure_paragraph(doc, address, style)

doc =
  doc
  |> PDF.keep_together(fn group ->
    group
    |> PDF.paragraph("Ship to", font: :helvetica_bold)
    |> PDF.space(4)
    |> PDF.paragraph(address, style)
  end)
  |> PDF.space(12)
```

- `space/2` consumes a gap, moving the entire gap to a fresh page if needed. `ensure_space/2` starts a new page only when the requested space is unavailable and leaves it free for the next element.
- `keep_together/2` lays out its callback once against a fresh page body, then places the group at the current cursor if it fits. Use `flow_block/3` for positioned graphics inside a group. Explicit page breaks and groups taller than the body raise `ArgumentError`.
- For a single paragraph, `keep_together: true` requires the entire paragraph to fit on one page. Give a heading `keep_with_next: 28` to leave 28 points below its last line. Combine both options for a wrapped heading.
- Set `orphans: 2, widows: 2` to request at least two lines before and after each automatic paragraph break. Both default to 1. Scribex relaxes these minima when they cannot fit on a full page. Form feeds force breaks.

### Multi-column layout

Give `columns/3` relative widths and one callback per column for independent content. The gap is in points and defaults to 16. Both columns start at the current cursor. Each callback runs once, and the next full-width element starts below the deepest column on the final page.

```elixir
doc =
  PDF.columns(doc, [3, 2], gap: 20, do: [
    fn left -> PDF.paragraph(left, "Atelier du Canal\n12 rue des Lilas\n69002 Lyon") end,
    fn right -> PDF.paragraph(right, "Invoice 02401\nDue 15 January", align: :right) end
  ])
  |> PDF.space(16)
```

For continuous flow, pass an integer and a single callback. Scribex fills equal-width columns from left to right, then starts another page. Each column on the first page starts below the preceding full-width content. Subsequent pages start below the page header.

```elixir
rows = Stream.map(1..120, fn i -> ["EXP-#{i}", rem(i, 17) + 1] end)

doc = PDF.columns(doc, 2, [gap: 20], fn column ->
  PDF.table(column, [{"Reference", {:flex, 1}}, {"Units", 60, :right}], rows,
    size: 10, padding: 3, striped: {"#FFFFFF", "#F2F7F6"})
end)
```

Use `next_column/1` for a manual break in continuous flow. `add_page/1` and form feeds always start a new page. Column labels repeat at each table continuation. `content_width/1` and `measure_paragraph/3` use the active column width. Positioned drawing still uses page coordinates. Use `flow_block/3` to get the current column's top-left position.

Use one column layout at a time. Wrap a short side-by-side section in `keep_together/2` to move it as a unit. Independent columns buffer the section’s pages until all callbacks finish. Continuous columns let `write_stream!/3` flush each completed page as it goes.

### Inline paragraph styles

Pass a list of strings and `{text, options}` spans to mix fonts and colors within a paragraph or table cell. Each span inherits the surrounding style and can override `:font`, `:color`, or both. Registered TrueType fonts work here too. Add `link: "https://…"` to make the visible text clickable. Each wrapped portion gets a link on its own page, aligned with the text. For external links, supply an absolute URI and percent-encode spaces or non-ASCII characters in the target.

```elixir
PDF.paragraph(doc, [
  "Balance due: ",
  {"€125.00", font: :helvetica_bold, color: "#15574F"},
  " by Friday."
], size: 12, width: 240)
```

Words wrap across span boundaries using each font’s metrics. Size, leading, and alignment apply to the whole paragraph. Newlines and form feeds work as they do in a plain string.

### Typography

```elixir
doc =
  PDF.new()
  |> PDF.paragraph("WATER USAGE", size: 10, character_spacing: 1.2)
  |> PDF.paragraph(
    [
      "The updated estimate for H", {"2", script: :subscript}, "O consumption is ",
      {"18", strikethrough: true}, " ", {"15", underline: true},
      " m", {"3", script: :superscript}, " per household this month."
    ],
    width: 220, align: :justify, kerning: true
  )
```

- `kerning: true` applies pair adjustments for Helvetica, Times and static TrueType fonts with horizontal format 0 pairs in the classic `kern` table. Courier remains monospaced. OpenType GPOS positioning is unsupported.
- `character_spacing: 0.5` adds half a point between adjacent glyphs. Negative values tighten the text. A span’s spacing applies after its glyphs, including at a change of style. Lines have no trailing adjustment. Kerning and extra spacing are off by default.
- `underline: true` and `strikethrough: true` follow the text color and size. Use `script: :superscript` or `script: :subscript` for raised or lowered text at 70% size. Return to `:normal` to restore the baseline. Leading stays fixed.
- `align: :justify` distributes extra space between words in wrapped paragraphs and table cells. Each final line, including lines terminated by an explicit newline or form feed, stays left aligned. Nonbreaking spaces keep their width.

Use the same font, fallback, script, kerning and spacing options in `measure/3` and `text/5`. For mixed styles, pass the spans and paragraph options to `measure_paragraph/3`.

### Internal links, bookmarks and contents

Give a paragraph or table heading an `:id` and link to it from any span with `link: "#shipments"` or `link: {:dest, "shipments"}`. The destination follows the first line through automatic page breaks. For a table, this includes the space needed by the column labels and first row.

```elixir
doc =
  PDF.new(page_numbers: true, table_of_contents: [title: "Dispatch report"])
  |> PDF.paragraph("Summary", id: "summary", bookmark: true, size: 20)
  |> PDF.paragraph(["See ", {"outstanding shipments", link: "#shipments", color: "#15574F"}])
  |> PDF.add_page()
  |> PDF.table(
    [{"Reference", 160}, {"Units", 90, :right}],
    [["EXP-02401", 14], ["EXP-02402", 8]],
    heading: {"Outstanding shipments", id: "shipments", bookmark: true, level: 2}
  )
  |> PDF.paragraph([{"Back to summary", link: "#summary"}])

PDF.write!("report.pdf", doc)
```

- `bookmark: true` uses the paragraph or heading text in the PDF reader’s outline. Pass a string for a shorter title. Start at level 1, increase by one for children, and return to a previous level for a sibling.
- `PDF.destination(doc, "summary")` and `PDF.bookmark(doc, "Summary", id: "summary")` mark the current cursor directly. IDs are unique, nonempty UTF-8 strings. The `scribex:` prefix is reserved.
- `link: {:page, 1}` targets the first page of the final document, counting any contents pages. Named links can point forward or backward. Both writers check for duplicate IDs, missing targets and skipped bookmark levels during finalization.
- `table_of_contents: true` prepends linked entries with final page numbers when bookmarks exist. A keyword list accepts `:title`, `:font`, `:fallback`, `:size`, `:leading`, `:color` and `:indent` in points. Choose fonts that cover the printed titles and page numbers. Bookmark metadata supports Unicode independently of the page font.

### Keeping a section heading with its table

Pass `:heading` to `table/4` to keep a section title with the column labels and the first row. The heading can be a string, a list of spans, or `{text, options}` with `:font`, `:size`, `:color`, `:leading`, and `:align`. It defaults to bold Helvetica and wraps to the combined column width. If the first row is too tall to fit with the heading on a fresh page, its first fragment stays with the heading. Only the column labels repeat on continuation pages. An empty table displays its heading and labels together.

```elixir
PDF.table(doc, [{"Shipment", 160}, {"Balance", 90, :right}], [
  [[{"EXP-02401", link: "https://example.com/shipments/02401"}],
   [{"€125.00", font: :helvetica_bold, color: "#A32C23"}]]
], heading: {"Outstanding shipments", size: 16, leading: 24})
```

Strings, numbers, and charlists are accepted as ordinary cells. Use newlines for explicit breaks inside cells. Row pagination respects the cell padding and each column’s alignment.

### Sizing and styling tables

```elixir
columns = [{"Order", :auto}, {"Item", {:flex, 2}}, {"Units", 48, :right}, {"Price", {:flex, 1}, :right}]
rows = [
  [{"0142", rowspan: 2, valign: :middle}, "Notebook", 2, "10 €"],
  ["Pencil", 1, "2 €"],
  [{"Delivery", colspan: 3, background: "#E8F4F2", padding: 8}, "3 €"]
]

PDF.table(doc, columns, rows,
  striped: {"#FFFFFF", "#F5F7FA"},
  borders: :all, border_color: "#CCD5DA", border_width: 0.5,
  footer_rows: [
    [{"Subtotal", colspan: 3}, "15 €"],
    [{"Total incl. tax", colspan: 3}, "18 €"]
  ]
)
```

Numeric widths are fixed points including padding. `:auto` sizes a column from its label, totals and the first 50 groups of body rows. Each ordinary row forms one group. Row spans join adjacent rows into a group. Scribex samples single-column cells, shrinks automatic widths when needed, then divides the remaining space among `{:flex, weight}` columns by weight, allowing for minimum glyph widths. Later rows wrap to these widths. A column must accommodate each glyph and its padding.

Wrap a value or a list of styled spans in `{value, options}` to set `:align`, `:valign` (`:top`, `:middle`, `:bottom`), `:background` or `:padding`. A cell background overrides the stripe. Use positive integer `:colspan` and `:rowspan` values and omit the cells they cover. Body rows joined by a span stay together when possible. Oversized groups continue under repeated labels, retaining the original stripe colors.

Choose `:horizontal` (default), `:vertical`, `:all` or `:none` for `:borders`. Use `footer: [{"Total", colspan: 3}, "18 €"]` for one total, or `:footer_rows` for several. Totals appear once, with the final body row when they fit together. Set `:footer_fill` and `:footer_font` to style them.

### Positioned graphics

Draw a dashed circle around a filled triangle with two vector operations.

```elixir
doc =
  PDF.new()
  |> PDF.circle(64, 64, 14, stroke: "#15574F", line_width: 2, dash: {4, 2})
  |> PDF.polygon([{59, 57}, {71, 64}, {59, 71}], fill: {21, 87, 79})
```

Use `flow_block/3` after a paragraph or table to reserve space for positioned graphics. The callback receives the top-left corner, on a fresh page if the block needs one. Include any desired spacing in the height.

```elixir
symbol = Scribex.QRCode.encode!("EXP-00123456")

doc = PDF.flow_block(doc, symbol.modules * 2 + 6, fn page, x, y ->
  PDF.qr_code(page, x, y, symbol, module_size: 2)
end)
```

### Reusable drawing components

`register_component/4` runs a drawing callback once on a local canvas. Its origin is the top-left corner and its bounds clip the artwork. Use `component/5` to place the resulting PDF Form XObject repeatedly, including inside page headers, footers and other components. The optional `:width` scales the drawing proportionally.

```elixir
doc =
  PDF.new()
  |> PDF.register_component(:paid, {60, 22}, fn canvas ->
    canvas
    |> PDF.rounded_rect(0, 0, 60, 22, 6, fill: "#DAEDE9")
    |> PDF.text(30, 15, "PAID", font: :helvetica_bold, size: 11,
      align: :center, color: "#15574F")
  end)
  |> PDF.component(48, 48, :paid)
  |> PDF.component(48, 90, :paid, width: 90)
```

Use a unique atom or string key. Components can use registered fonts, images, gradients, transforms and previously registered components. Placement leaves the flow cursor in place. To reserve space in a column, use `PDF.flow_block(column, 22, fn page, x, y -> PDF.component(page, x, y, :paid) end)`.

### Custom vector paths

`path/3` takes an ordered list of commands and the same drawing options as `polygon/3`. Coordinates are absolute points from the top left. An open stroke works for a line chart. To draw a filled shape with a curved edge, give `:curve_to` its two control points and endpoint, then use `:close` to stroke the edge back to the start.

```elixir
doc =
  PDF.new()
  |> PDF.path([{:move_to, 40, 90}, {:line_to, 64, 54}, {:line_to, 90, 72}],
    stroke: "#15574F", line_width: 2)
  |> PDF.path([{:move_to, 110, 90}, {:curve_to, 110, 42, 170, 42, 170, 90}, :close],
    fill: "#DAEDE9", stroke: "#15574F")
```

Use another `:move_to` to start a separate subpath within the same drawing operation.

### Transforms and clipping

`transform/3` scales and rotates around `:origin` (default `{0, 0}`), then translates the result. Positive angles rotate clockwise in degrees. Use one scale factor or an `{x, y}` pair. Negative factors mirror the drawing. The callback receives the page and returns it with positioned drawing applied.

```elixir
PDF.transform(doc, [translate: {180, 90}, rotate: -12, scale: 1.2], fn page ->
  page
  |> PDF.rounded_rect(-42, -15, 84, 30, 5, stroke: "#15574F", line_width: 2)
  |> PDF.text(0, 5, "PAID", align: :center, font: :helvetica_bold,
    size: 16, color: "#15574F", opacity: 0.8)
end)
```

`clip/3` takes a list of path commands or a shape tuple such as `{:rect, x, y, w, h}`, `{:rounded_rect, x, y, w, h, radius}`, `{:circle, cx, cy, radius}` or `{:ellipse, cx, cy, rx, ry}`. Both callbacks can be nested. Clips intersect and each scope restores the previous graphics state. Use `flow_block/3` around a scope to reserve space in the document.

### Gradient fills and opacity

Use a linear gradient between two points or a radial gradient between two circles. Supply at least two colors as hex strings or RGB tuples. Additional colors are spaced evenly. Coordinates use the same top-left origin as the drawing. The end colors extend beyond the gradient endpoints.

```elixir
sky = {:linear, {48, 48}, {48, 148}, ["#17304E", "#387792", "#E1BB84"]}
glow = {:radial, {196, 90, 0}, {196, 90, 35}, ["#FFFCDC", "#F8AF52"]}

PDF.clip(doc, {:rounded_rect, 48, 48, 220, 100, 12}, fn page ->
  page
  |> PDF.rect(48, 48, 220, 100, fill: sky)
  |> PDF.circle(196, 90, 35, fill: glow)
  |> PDF.ellipse(135, 157, 145, 44, fill: "#17304E", fill_opacity: 0.75,
    stroke: "#FFFFFF", stroke_opacity: 0.5)
end)
```

Shapes, lines and positioned text accept `:opacity` from 0 (transparent) to 1 (opaque). Shapes can override the fill and outline separately with `:fill_opacity` and `:stroke_opacity`. Both writers share identical gradients and opacity settings across pages and repeating headers and footers.

## Page sizes, margins and orientation

`new/1` and `add_page/2` accept `:size` as `:a4`, `:a4_landscape`, `:letter`, `:letter_landscape` or a custom `{width, height}` in points. Use `orientation: :landscape` or `:portrait` to arrange those dimensions. A single margin applies on all sides. A pair sets horizontal and vertical margins independently.

```elixir
doc =
  PDF.new(size: :letter, margin: 36)
  |> PDF.paragraph("Summary")
  |> PDF.add_page(orientation: :landscape, margin: {32, 24})
  |> PDF.table([{"Account", {:flex, 1}}, {"Amount", 120, :right}], rows)
  |> PDF.add_page(size: :letter, margin: 36)
  |> PDF.paragraph("Notes")
```

Omitted dimensions and margins carry forward. Automatic breaks, form feeds and `add_page/1` keep the current layout. Change geometry between column sections. `page_size/1` returns the physical `{width, height}` in points, while `content_width/1` measures usable width. Generated contents pages use the initial size, margins and regular header and footer.

### Repeating page headers and footers

Pass `:header`, `:footer`, or both to `new/1` or `write_stream!/3`. Each takes a height in points and a callback that draws from the top-left corner of the reserved area.

```elixir
PDF.new(
  header: {28, fn page, x, y ->
    PDF.text(page, x, y + 16, "Dispatch register", size: 16, font: :times_bold)
  end},
  footer: {18, fn page, x, y ->
    PDF.text(page, x, y + 10, "Warehouse operations", size: 9)
  end},
  first_page: [header: nil, footer: nil],
  page_numbers: [format: "Page {page} of {total}", align: :center]
)
```

The header starts at the top margin and the footer ends at the bottom margin. Paragraphs, tables and flow blocks use the space between them. The `:first_page` list can replace either region on the first body page with its own `{height, draw}` pair. Set a region to `nil` to reclaim its space. Omitted regions inherit the regular callbacks.

Use positioned drawing functions inside each callback. Text coordinates specify a baseline, so add the desired baseline offset to `y`. Each active region runs once per distinct page size and margins at finalization. Its drawing is clipped to the reserved rectangle and reused on matching pages, including explicit blank pages.

### Page numbering

`page_numbers: true` prints `1 / 10` in the bottom right margin. Pass a keyword list to change `:format`, `:align` (`:left`, `:center`, `:right`), `:position` (`:top` or `:bottom`), `:font`, `:color` and `:size`. Reserve a vertical margin of at least 20 points and twice the number font size. The count includes contents and blank pages.

Use the placeholders `{page}` and `{total}` in a template or return a single line from a callback. Return `nil` to omit a label. For example, to skip a cover and number the remaining pages from one, use the following options.

```elixir
PDF.new(page_numbers: [
  position: :top,
  format: fn
    1, _ -> nil
    page, total -> "Page #{page - 1} of #{total - 1}"
  end
])
```

Formatting only changes the printed label. Links and contents entries still refer to physical pages.

## Large reports

`write_stream!/3` writes completed pages to a temporary file beside the destination, then renames it into place after the callback succeeds. Use a single document pipeline within the callback. Memory use includes the current page, shared resources, page references, navigation entries, and the largest group of connected rows. Automatic widths buffer batches of up to 50 groups. Table totals require one group of lookahead. Rows are enumerated once. Finalization adds page totals and builds any requested contents pages in memory.

```elixir
rows = Stream.map(1..10_000, fn n -> ["EXP-#{n}", n] end)

PDF.write_stream!("shipments.pdf", [page_numbers: true], fn doc ->
  PDF.table(doc, [{"Shipment", 200}, {"Units", 80, :right}], rows)
end)
```

Run `mix compile` first, then `mix run bench/large_table.exs buffered /tmp/report.pdf 10000` and repeat with `stream`. Each run reports elapsed milliseconds, rows per second and output bytes. To compare peak resident memory in separate VMs, prefix each command with `/usr/bin/time -l` on macOS or `/usr/bin/time -v` on Linux.

## Vector Code 128 barcodes

```elixir
symbol = Scribex.Code128.encode!("EXP-00123456")
doc = Scribex.new() |> Scribex.code128(48, 60, symbol, module_width: 1.5, height: 44)
Scribex.write!("label.pdf", doc)
```

You can also pass the ASCII payload directly to `code128/5`. The top-left position includes a white quiet zone of ten modules on each side. Reserve `symbol.modules * module_width` points horizontally and `height` points vertically. The writer fills PDF rectangles and leaves the flow cursor in place.

Encoding accepts nonempty 7-bit ASCII, preserves leading zeros, selects among sets A, B and C, and adds the modulo-103 check character. For a human-readable caption, position regular text below the symbol.

## Vector QR Codes

```elixir
doc =
  Scribex.new()
  |> Scribex.qr_code(48, 60, "Réception à Lyon", module_size: 3, error_correction: :q)

Scribex.write!("qr-label.pdf", doc)
```

The position is the top-left corner of the white square, including a quiet zone of four modules on each edge. Each module is `module_size` points wide and high (default 3). The writer fills horizontal runs of dark modules with PDF rectangles and keeps the flow cursor in place.

Use `Scribex.QRCode.encode!(payload, error_correction: :q)` to precompute a symbol. Its printed side is `symbol.modules * module_size` points. Pass the symbol directly to `qr_code/5` to reuse it across pages.

The encoder selects a numeric, alphanumeric or byte segment, evaluates eight masks, and chooses the smallest Model 2 version that fits that segment. Set `:version` to an integer from 1 to 40 for fixed-size labels. Correction levels are `:l`, `:m` (default), `:q` and `:h`. Non-ASCII UTF-8 text includes its encoding declaration (ECI 26). Binary payloads are preserved byte for byte. An oversized payload raises `ArgumentError`.

## Fonts and Unicode

The twelve built-in faces cover the regular, bold, italic/oblique and bold-italic variants of Helvetica, Courier and Times. They use WinAnsi and need no font files. Titles and author metadata support Unicode independently of the page font.

For a wider character repertoire, pass a trusted, embeddable static TrueType font from your application.

```elixir
doc =
  PDF.new()
  |> PDF.register_font(:body, File.read!("priv/fonts/body.ttf"))
  |> PDF.paragraph("Athènes · Αθήνα", font: :helvetica, fallback: [:body])
```

For each missing glyph, Scribex tries the fonts in `:fallback` in order, then raises with the Unicode code point if none can draw it. The list can contain built-in faces and registered keys. A span may supply its own list. Unused fonts and fonts used only to measure text stay out of the PDF.

Both writers subset used TrueType fonts at finalization. Each subset includes the outlines needed by composite characters, and a ToUnicode map preserves search and copy even when characters share a glyph. To embed the entire file, use `PDF.register_font(doc, :body, bytes, subset: false)`. Scribex also embeds the full font when its flags prohibit subsetting and rejects restricted embedding.

The reader supports Unicode cmap formats 4 and 12. Text is laid out in logical order with one glyph per NFC-normalized scalar. Scripts requiring contextual shaping or bidirectional layout need a different text-layout engine. OpenType CFF, collections and variable fonts are unsupported.

## Run the example and tests

Run `mix run examples/page_layouts.exs /tmp/print-run.pdf` for a portrait cover and landscape job list, or `mix run examples/dispatch.exs /tmp/dispatch.pdf` for the two-page dispatch register. Run `mix test` for the regression suite. The small test fonts contain original geometric shapes covering Unicode aliases and BMP/non-BMP mapping.

CI also runs `mix test --include reader` with Python 3, `pypdf`, and Poppler’s `pdftoppm` installed. This checks text extraction, page totals and PNG transparency, and compares rendered pages with full and subset fonts from both writers.

After running both 10,000-row benchmarks, CI checks generated PDFs with `python3 test/check_pdfs.py tmp`. This uses the test-only Python package `pikepdf` to run libqpdf syntax checks with recovery disabled. You can also pass individual PDF paths.
