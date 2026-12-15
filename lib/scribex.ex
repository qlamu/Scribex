defmodule Scribex do
  @moduledoc """
  A dependency-free PDF 1.4 writer for Elixir. Build a document with a pipeline,
  render it to a binary, or pass plain text directly to `write!/2`.

      doc =
        Scribex.new(title: "Relevé de décembre")
        |> Scribex.paragraph("Relevé de décembre", font: :helvetica_bold, size: 22)
        |> Scribex.table([{"Article", 260}, {"Total", 100}], [["Café", "125 €"]])

      Scribex.write!("releve.pdf", doc)

  Coordinates are points from the top left. Flow starts below the top margin and any header.
  Paragraphs and tables advance the cursor and paginate. Positioned primitives
  leave the cursor in place and may intentionally draw outside the page.
  """

  alias Scribex.{
    Columns,
    Component,
    Font,
    Graphics,
    JPEG,
    Layout,
    Navigation,
    PNG,
    TrueType,
    Writer
  }

  defstruct width: 595.28,
            height: 841.89,
            left: 48,
            top: 48,
            header: {0, nil},
            footer: {0, nil},
            cursor: 48,
            group: nil,
            columns: nil,
            finished: [],
            output: nil,
            ops: [],
            links: [],
            page_index: 1,
            marks: [],
            targets: MapSet.new(),
            table_of_contents: false,
            fonts: %{},
            images: %{},
            components: %{},
            component_refs: nil,
            opacities: %{},
            shadings: %{},
            used: %{},
            compress: true,
            page_numbers: false,
            title: "",
            author: ""

  @opaque t :: %__MODULE__{}
  @type source :: t() | String.t()
  @type column_builder :: (t() -> t())
  @type link :: String.t() | {:dest, String.t()} | {:page, pos_integer()}
  @type span ::
          String.t()
          | {String.t(),
             [
               font: atom(),
               color: String.t() | {byte(), byte(), byte()},
               link: link(),
               fallback: [atom()],
               kerning: boolean(),
               character_spacing: number(),
               script: :normal | :superscript | :subscript,
               underline: boolean(),
               strikethrough: boolean()
             ]}
  @type path_command ::
          {:move_to, number(), number()}
          | {:line_to, number(), number()}
          | {:curve_to, number(), number(), number(), number(), number(), number()}
          | :close
  @type_keys Scribex.Typography.keys()
  @style_keys [:font, :size, :leading, :color, :align | @type_keys]
  @paragraph_keys [
    :id,
    :bookmark,
    :level,
    :width,
    :keep_together,
    :keep_with_next,
    :orphans,
    :widows | @style_keys
  ]

  @doc """
  Start a document. Options include `:size` (`:a4`, `:letter`, `:a4_landscape`
  or `{width, height}`), `:margin` (points or `{horizontal, vertical}`),
  `:title`, `:author`, `:compress`, `:page_numbers`, `:header` and `:footer`.

  Set either `:header` or `:footer` to `{height, fn page, x, y -> ... end}`.
  The callback receives the region's top-left corner in points. Return the page
  after drawing with positioned primitives such as `text/5` or `image/5`.
  Each callback runs once per render, with access to registered fonts. Its drawing
  is clipped to the reserved region and repeated on every page, including empty
  pages. Built-in page numbers appear in the bottom margin below the footer.

  Set `table_of_contents: true` to prepend linked contents pages based on the
  bookmarks. Pass a keyword list to customize `:title`, `:font`, `:fallback`, `:size`,
  `:leading`, `:color` and `:indent`.
  """
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    opts =
      Keyword.validate!(opts,
        size: :a4,
        margin: 48,
        title: "",
        author: "",
        compress: true,
        header: nil,
        footer: nil,
        table_of_contents: false,
        page_numbers: false
      )

    {w, h} =
      case opts[:size] do
        :a4 -> {595.28, 841.89}
        :letter -> {612, 792}
        :a4_landscape -> {841.89, 595.28}
        {w, h} when is_number(w) and is_number(h) -> {w, h}
        _ -> raise ArgumentError, "invalid page size"
      end

    {mx, my} =
      case opts[:margin] do
        {mx, my} -> {mx, my}
        n -> {n, n}
      end

    unless is_number(mx) and is_number(my) and mx >= 0 and my >= 0 and w > 2 * mx and h > 2 * my,
      do: raise(ArgumentError, "margins must leave a positive content area")

    unless is_boolean(opts[:compress]), do: raise(ArgumentError, "compress must be boolean")

    {header_height, _} = header = page_region!(opts[:header], :header)
    {footer_height, _} = footer = page_region!(opts[:footer], :footer)

    if h - 2 * my <= header_height + footer_height,
      do: raise(ArgumentError, "header and footer must leave a positive body height")

    unless is_boolean(opts[:page_numbers]) and (not opts[:page_numbers] or my >= 20),
      do:
        raise(
          ArgumentError,
          "page_numbers must be boolean and needs a vertical margin of 20 points"
        )

    for key <- [:title, :author] do
      unless is_binary(opts[key]) and String.valid?(opts[key]),
        do: raise(ArgumentError, "#{key} must be UTF-8")
    end

    %__MODULE__{
      width: w,
      height: h,
      left: mx,
      top: my,
      header: header,
      footer: footer,
      table_of_contents: Navigation.contents_options(opts[:table_of_contents]),
      cursor: my + header_height,
      title: opts[:title],
      author: opts[:author],
      page_numbers: opts[:page_numbers],
      compress: opts[:compress]
    }
  end

  defp page_region!(nil, _name), do: {0, nil}

  defp page_region!({height, draw}, _name)
       when is_number(height) and height > 0 and is_function(draw, 3),
       do: {height, draw}

  defp page_region!(_, name),
    do:
      raise(
        ArgumentError,
        "#{name} expects {height, draw} with a positive height and a 3-argument callback"
      )

  @doc """
  Register a static TrueType font. Used fonts are subset at render time unless
  their embedding flags forbid it. Set `subset: false` to embed the full font.
  """
  @spec register_font(t(), atom(), binary()) :: t()
  @spec register_font(t(), atom(), binary(), keyword()) :: t()
  def register_font(doc, key, data, opts \\ []) when is_atom(key) and is_binary(data) do
    if Font.standard?(key) or Map.has_key?(doc.fonts, key),
      do: raise(ArgumentError, "font already registered: #{key}")

    subset = Keyword.validate!(opts, subset: true)[:subset]
    unless is_boolean(subset), do: raise(ArgumentError, "subset must be a boolean")
    font = TrueType.parse!(data)
    %{doc | fonts: Map.put(doc.fonts, key, %{font | subset: subset and font.subset})}
  end

  @doc "Start another page with the document's page size and margins."
  def add_page(doc), do: Layout.new_page(doc)

  @doc """
  Arranges content in columns with a gap in points (default 16). Pass an
  integer and a single callback for continuous flow. Pass a list of relative
  widths and one callback per column for independent side-by-side content.
  Supply the callback or list under `:do`. Flow resumes below the deepest
  column on the final page.
  """
  @spec columns(
          t(),
          pos_integer() | [number()],
          keyword() | column_builder() | [column_builder()]
        ) :: t()
  def columns(doc, widths, build) when is_function(build, 1), do: columns(doc, widths, [], build)

  def columns(doc, widths, [first | _] = callbacks) when is_function(first, 1),
    do: columns(doc, widths, [], callbacks)

  def columns(doc, widths, opts) when is_list(opts) do
    {build, opts} = Keyword.pop(opts, :do)
    columns(doc, widths, opts, build)
  end

  @doc "Like `columns/3`, with the callback or list of callbacks as the last argument."
  @spec columns(t(), pos_integer() | [number()], keyword(), column_builder() | [column_builder()]) ::
          t()
  def columns(doc, widths, opts, build), do: Columns.draw(doc, widths, opts, build)

  @doc "Move to the next continuous column, starting a page after the last column."
  @spec next_column(t()) :: t()
  def next_column(doc), do: Columns.next(doc)

  @doc "Name the current flow position for internal links. IDs must be unique UTF-8 strings."
  @spec destination(t(), String.t()) :: t()
  def destination(doc, id), do: Navigation.place(doc, Navigation.entry(nil, id: id))

  @doc """
  Add a PDF bookmark at the current cursor. Set `:id` to also name the destination.
  The first bookmark has level 1. Increase `:level` by one to start a child list.
  Use the `:bookmark` option on a paragraph or table heading for automatic placement.
  """
  @spec bookmark(t(), String.t(), keyword()) :: t()
  def bookmark(doc, title, opts \\ []) do
    opts = Keyword.validate!(opts, [:id, :level])
    Navigation.place(doc, Navigation.entry(title, Keyword.put(opts, :bookmark, true)))
  end

  @doc "Usable width in points of the current column or page body."
  @spec content_width(t()) :: number()
  def content_width(doc), do: Layout.width(doc)

  @doc "Points available below the cursor, above the footer and bottom margin."
  @spec remaining_height(t()) :: number()
  def remaining_height(doc), do: max(0, Layout.remaining(doc))

  @doc "Advance to the next suitable column or page if fewer than the requested points remain."
  @spec ensure_space(t(), number()) :: t()
  def ensure_space(doc, height) when is_number(height) and height >= 0 do
    if height > Layout.capacity(doc) + 1.0e-8,
      do: raise(ArgumentError, "space exceeds the page body")

    Layout.ensure_room(doc, height)
  end

  def ensure_space(_, _), do: raise(ArgumentError, "space must be nonnegative")

  @doc "Advance by the given points, moving the entire gap to a fresh column or page if necessary."
  @spec space(t(), number()) :: t()
  def space(doc, height) do
    page = ensure_space(doc, height)
    %{page | cursor: page.cursor + height}
  end

  @doc """
  Lay out a group of flow elements once and place it on one page. Use
  `flow_block/3` for graphics relative to the group. A page break or a group
  taller than the page body raises `ArgumentError`.
  """
  @spec keep_together(t(), (t() -> t())) :: t()
  def keep_together(doc, build) when is_function(build, 1), do: Layout.keep_together(doc, build)

  @doc """
  Reserve a block of the given height, starting a fresh page if necessary.
  The callback receives the document and the top-left coordinates in points.
  Return the document after using positioned drawing functions inside the block.
  The next flow element starts immediately below the reserved area.
  """
  @spec flow_block(t(), number(), (t(), number(), number() -> t())) :: t()
  def flow_block(doc, height, draw) when is_function(draw, 3),
    do: Layout.flow_block(doc, height, draw)

  @doc """
  Register a reusable PDF Form XObject. The callback draws once on a local
  canvas with its top-left corner at (0, 0). The component bounds clip the
  drawing. Previously registered components can be placed inside it.
  """
  @spec register_component(t(), atom() | String.t(), {number(), number()}, (t() -> t())) :: t()
  def register_component(doc, key, size, draw), do: Component.register(doc, key, size, draw)

  @doc """
  Draw a registered component at the given top-left point. An optional
  `:width` scales the component proportionally. Leaves the flow cursor in place.
  """
  @spec component(t(), number(), number(), atom() | String.t(), keyword()) :: t()
  def component(doc, x, y, key, opts \\ []), do: Component.place(doc, x, y, key, opts)

  @doc """
  Flow a string or a list of inline spans as one paragraph. Spans are strings or
  `{text, options}` pairs with optional `:font`, `:color` and `:link`. A link can
  be an absolute URI, `"#section"`, `{:dest, "section"}` or `{:page, 2}`. Each span
  inherits the paragraph style. An entire grapheme uses the style of its start.

  Paragraphs and spans accept an ordered `:fallback` list of font keys,
  `kerning: true`, `:character_spacing` in points, `underline: true`,
  `strikethrough: true` and `:script` (`:normal`, `:superscript` or `:subscript`).
  Set `:size`, `:leading`, `:width` and `:align` on the paragraph. Alignment
  applies to each complete line. Use `align: :justify` to expand word spaces
  on soft wraps. A newline starts a line and a form feed forces
  a new page. Use `:orphans` and `:widows` to request minimum line counts
  before and after a break (default 1). Use `keep_together: true` to keep
  the paragraph on one page, or `:keep_with_next` to leave a specified
  number of points after the final line, for example below a heading.
  Set `:id` to name the first line's position after pagination. Use
  `bookmark: true` for the text as a bookmark title or supply a title string
  and an optional `:level` for nested bookmarks.
  """
  @spec paragraph(t(), String.t() | [span()], keyword()) :: t()
  def paragraph(doc, text, opts \\ []) when is_binary(text) or is_list(text) do
    Layout.paragraph(doc, text, Keyword.validate!(opts, @paragraph_keys))
  end

  @doc """
  Measure wrapped text without drawing. Height is line count times leading,
  excluding unused space at page breaks. Accepts the same text and options as `paragraph/3`.
  """
  @spec measure_paragraph(t(), String.t() | [span()], keyword()) ::
          %{line_count: pos_integer(), height: number()}
  def measure_paragraph(doc, text, opts \\ []) when is_binary(text) or is_list(text) do
    Layout.measure_paragraph(doc, text, Keyword.validate!(opts, @paragraph_keys))
  end

  @doc "Measure a single line in points, including font fallback, kerning, character spacing and script scaling."
  def measure(doc, text, opts \\ []) do
    style = Layout.style(doc, Keyword.validate!(opts, [:font, :size | @type_keys]))
    text |> Layout.single_line(style) |> Layout.advance(style.size)
  end

  @doc """
  Transform positioned drawing inside a callback. Scale first, rotate clockwise
  in degrees around `:origin` (default `{0, 0}`), then apply `:translate`.
  `:scale` accepts a number or an `{x, y}` pair. Negative scales reflect the drawing.
  Supply a one-argument callback as the last argument or under `:do`.
  """
  @spec transform(t(), keyword(), (t() -> t())) :: t()
  def transform(doc, opts, draw), do: Graphics.transform(doc, opts, draw)

  @doc "Keyword form of `transform/3`."
  @spec transform(t(), keyword()) :: t()
  def transform(doc, opts) do
    {draw, opts} = Keyword.pop(opts, :do)
    transform(doc, opts, draw)
  end

  @doc """
  Clip positioned drawing to a path command list, `{:rect, x, y, w, h}`,
  `{:rounded_rect, x, y, w, h, radius}`, `{:circle, x, y, radius}`, or
  `{:ellipse, x, y, rx, ry}`. Nested clips intersect.
  """
  @spec clip(t(), tuple() | [path_command()], (t() -> t())) :: t()
  def clip(doc, path, draw), do: Graphics.clip(doc, path, draw)

  @doc """
  Draw a line with its baseline at y. For centered or right alignment, x is the
  anchor. Accepts `:opacity` from 0 to 1 and the typography options of `paragraph/3`.
  Justification requires wrapped text.
  """
  def text(doc, x, y, text, opts \\ []) when is_number(x) and is_number(y) do
    style =
      Layout.style(
        doc,
        Keyword.validate!(opts, [:font, :size, :color, :align, :opacity | @type_keys])
      )

    if style.align == :justify, do: raise(ArgumentError, "justification needs a paragraph width")

    Graphics.opacity(doc, opts, fn page ->
      Layout.draw_text_line(page, Layout.single_line(text, style), style, x, y, 0)
    end)
  end

  @doc "Draw a line with optional :color, :width, :opacity and :dash ({on, off} in points)."
  @spec line(t(), number(), number(), number(), number(), keyword()) :: t()
  def line(doc, x1, y1, x2, y2, opts \\ []) do
    opts =
      Keyword.validate!(opts, [:opacity, :stroke_opacity, color: "#18232C", width: 1, dash: nil])

    Graphics.opacity(doc, opts, fn page ->
      Layout.line(
        page,
        x1,
        y1,
        x2,
        y2,
        Layout.color(opts[:color]),
        Layout.positive!(opts[:width], :width),
        opts[:dash]
      )
    end)
  end

  @doc """
  Draw a rectangle from its top-left corner. Closed shapes accept `:fill`,
  `:stroke`, `:line_width` and `:dash` (a pair of positive on/off lengths in points).
  Colors can be `"#RRGGBB"` or `{red, green, blue}` with integer channels from 0 to 255.
  Gradient fills use `{:linear, from, to, colors}` with two points or
  `{:radial, from, to, colors}` with two `{x, y, radius}` circles.
  Set `:opacity` or independent `:fill_opacity` and `:stroke_opacity` from 0 to 1.
  The default is a solid outline. Providing only a fill paints the interior.
  """
  @spec rect(t(), number(), number(), number(), number(), keyword()) :: t()
  def rect(doc, x, y, w, h, opts \\ []) do
    path = Graphics.path(doc, {:rect, x, y, w, h})
    paint_shape(doc, path, opts)
  end

  @doc "Draw a rectangle with circular corners. Radius must fit within half the shorter side."
  @spec rounded_rect(t(), number(), number(), number(), number(), number(), keyword()) :: t()
  def rounded_rect(doc, x, y, w, h, radius, opts \\ []) do
    paint_shape(doc, Graphics.path(doc, {:rounded_rect, x, y, w, h, radius}), opts)
  end

  @doc "Draw an ellipse centered at (cx, cy) with horizontal and vertical radii."
  @spec ellipse(t(), number(), number(), number(), number(), keyword()) :: t()
  def ellipse(doc, cx, cy, rx, ry, opts \\ []) do
    paint_shape(doc, Graphics.path(doc, {:ellipse, cx, cy, rx, ry}), opts)
  end

  @doc "Draw a circle centered at (cx, cy) with a positive radius in points. Accepts the same options as `rect/6`."
  @spec circle(t(), number(), number(), number(), keyword()) :: t()
  def circle(doc, cx, cy, radius, opts \\ []) do
    ellipse(doc, cx, cy, radius, radius, opts)
  end

  @doc "Draw a closed polygon through at least three {x, y} points in order. Accepts the same options as `rect/6`."
  @spec polygon(t(), [{number(), number()}], keyword()) :: t()
  def polygon(doc, vertices, opts \\ []) do
    paint_shape(doc, Layout.polygon_path(doc, vertices), opts)
  end

  @doc """
  Draw a vector path in points from the top left. Start with `{:move_to, x, y}`,
  then use `{:line_to, x, y}` or `{:curve_to, cx1, cy1, cx2, cy2, x, y}`.
  A cubic curve takes two control points followed by its endpoint.

  Another move starts a separate subpath. `:close` joins the current subpath
  back to its starting point. Filling implicitly closes open subpaths for the
  fill operation. Use `:close` to stroke the closing edge as well.

  Accepts the same `:fill`, `:stroke`, `:line_width` and `:dash` options as
  `rect/6`. The default is a solid stroke. Drawing leaves the flow cursor in place.
  """
  @spec path(t(), [path_command(), ...], keyword()) :: t()
  def path(doc, commands, opts \\ []) do
    paint_shape(doc, Layout.path(doc, commands), opts)
  end

  defp paint_shape(doc, path, opts) do
    opts =
      Keyword.validate!(opts, [
        :fill,
        :stroke,
        :line_width,
        :dash,
        :opacity,
        :fill_opacity,
        :stroke_opacity
      ])

    {doc, fill} = Graphics.fill(doc, opts[:fill])

    stroke =
      cond do
        opts[:stroke] -> Layout.color(opts[:stroke])
        fill -> nil
        true -> Layout.color("#18232C")
      end

    weight = Layout.positive!(Keyword.get(opts, :line_width, 1), :line_width)

    Graphics.opacity(doc, opts, fn page ->
      Layout.paint(page, path, fill, stroke, weight, opts[:dash])
    end)
  end

  @doc """
  Draw a vector Code 128 barcode at the top-left (x, y). Accepts ASCII data or
  a precomputed `Scribex.Code128` symbol. The width is the symbol's module
  count times `:module_width` (default 1.2 pt). Height defaults to 40 pt.
  Both quiet zones are included in the painted white background.
  """
  @spec code128(t(), number(), number(), binary() | Scribex.Code128.t(), keyword()) :: t()
  def code128(doc, x, y, data, opts \\ []) when is_number(x) and is_number(y) do
    symbol =
      case data do
        %Scribex.Code128{} -> data
        _ -> Scribex.Code128.encode!(data)
      end

    Scribex.Code128.draw(doc, x, y, symbol, opts)
  end

  @doc """
  Draw a vector QR Code at the top-left (x, y), including a white margin of
  four modules on each side. Accepts a binary or a precomputed QRCode symbol.
  Set `:module_size` in points (default 3). For a binary payload you may also
  pass `:error_correction` and `:version` as in `Scribex.QRCode.encode!/2`.
  """
  @spec qr_code(t(), number(), number(), binary() | Scribex.QRCode.t(), keyword()) :: t()
  def qr_code(doc, x, y, data, opts \\ []) when is_number(x) and is_number(y) do
    case data do
      %Scribex.QRCode{} = symbol ->
        Scribex.QRCode.draw(doc, x, y, symbol, opts)

      data when is_binary(data) ->
        {drawing, encoding} = Keyword.split(opts, [:module_size])
        Scribex.QRCode.draw(doc, x, y, Scribex.QRCode.encode!(data, encoding), drawing)
    end
  end

  @doc "Place JPEG or PNG bytes at (x,y) with a given width in points. Preserves aspect ratio and PNG transparency, and reuses identical images across pages."
  @spec image(t(), number(), number(), binary(), number()) :: t()
  def image(doc, x, y, bytes, width) when is_number(x) and is_number(y) and is_binary(bytes) do
    width = Layout.positive!(width, :width)

    {image, images} =
      case Map.fetch(doc.images, bytes) do
        {:ok, image} ->
          {image, doc.images}

        :error ->
          image = Map.put(image_info!(bytes), :tag, "Im#{map_size(doc.images) + 1}")
          {image, Map.put(doc.images, bytes, image)}
      end

    height = width * image.height / image.width

    Layout.op(%{doc | images: images}, [
      "q ",
      Layout.number(width),
      " 0 0 ",
      Layout.number(height),
      " ",
      Layout.number(x),
      " ",
      Layout.number(doc.height - y - height),
      " cm /",
      image.tag,
      " Do Q\n"
    ])
  end

  defp image_info!(<<137, "PNG\r\n", 26, 10, _::binary>> = bytes), do: PNG.info!(bytes)

  defp image_info!(<<0xFF, 0xD8, _::binary>> = bytes) do
    info = JPEG.info!(bytes)
    Map.merge(info, %{space: "/" <> info.space, data: bytes, filter: "/DCTDecode", mask: nil})
  end

  defp image_info!(_), do: raise(ArgumentError, "expected JPEG or PNG image bytes")

  @doc """
  Flow a table from the current cursor. Columns are `{label, width}` pairs,
  optionally extended to `{label, width, alignment}`. Widths are points,
  `:auto` (sampled content) or `{:flex, weight}` shares of the remaining width.
  Cells wrap, headers repeat and rows stay together if they fit on a fresh
  page. Taller rows continue across pages. Accepts `:font`, `:size`, `:leading`,
  `:color`, `:align`, `:header_font`, `:header_fill` and `:padding`. Cells can
  contain the same styled spans as a paragraph.
  Use `:heading` (text, spans, or `{text, paragraph_style_options}`) to keep a
  section title on the page with the header and first row. If the first row is
  too tall, its first fragment stays with the heading. The heading options
  also accept `:id`, `:bookmark` and `:level`. Rows may be a stream.

  Wrap a cell as `{value, options}` for `:background`, `:padding`, `:align`,
  `:valign` (top, middle, bottom), `:colspan` or `:rowspan`. Omit covered cells.
  Use `:striped` with a pair of colors, `:borders` (horizontal, vertical, all,
  or none), `:border_color` and `:border_width`. Pass `:footer` for one total
  or `:footer_rows` for multiple totals at the end. Use `:footer_fill` and
  `:footer_font` to style them.
  """
  def table(doc, columns, rows, opts \\ []) when is_list(columns) do
    Scribex.Table.draw(
      doc,
      columns,
      rows,
      Keyword.validate!(
        opts,
        @style_keys ++
          [
            :header_font,
            :header_fill,
            :padding,
            :heading,
            :striped,
            :borders,
            :border_color,
            :border_width,
            :footer,
            :footer_rows,
            :footer_fill,
            :footer_font
          ]
      )
    )
  end

  @doc "Build the complete PDF as iodata, suitable for IO.binwrite/2."
  @spec to_iodata(source()) :: iodata()
  def to_iodata(%__MODULE__{output: nil} = doc), do: Writer.document(doc)

  def to_iodata(%__MODULE__{}),
    do: raise(ArgumentError, "streaming documents are finalized by write_stream!/3")

  def to_iodata(text) when is_binary(text) do
    # Keep the original text API's 75 columns, 50 lines and baseline at 785 pt.
    new(margin: {50, 45.89}, compress: false)
    |> paragraph(text, font: :courier, size: 11, leading: 15, color: "#000000")
    |> to_iodata()
  end

  @doc "Return the complete PDF as a binary."
  @spec render(source()) :: binary()
  def render(source), do: source |> to_iodata() |> IO.iodata_to_binary()

  @doc "Write the PDF. Raises File.Error on a filesystem error."
  @spec write!(Path.t(), source()) :: :ok
  def write!(path, source), do: File.write!(path, to_iodata(source))

  @doc """
  Build a PDF directly to a file, flushing completed pages during layout.
  Accepts the same options as `new/1`. Build and return one document pipeline
  inside the callback, in the calling process. Once a page is flushed, continue
  from the returned document. The destination is replaced after successful completion.
  """
  @spec write_stream!(Path.t(), keyword(), (t() -> t())) :: :ok
  def write_stream!(path, opts \\ [], build) when is_function(build, 1),
    do: Writer.write_stream!(path, new(opts), build)
end
