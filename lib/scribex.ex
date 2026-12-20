defmodule Scribex do
  @moduledoc """
  A dependency-free PDF writer for Elixir. Build a document with a pipeline,
  render it to a binary, or pass plain text directly to `write!/2`.

      doc =
        Scribex.new(title: "Relevé de décembre")
        |> Scribex.paragraph("Relevé de décembre", font: :helvetica_bold, size: 22)
        |> Scribex.table([{"Article", 260}, {"Total", 100}], [["Café", "125 €"]])

      Scribex.write!("releve.pdf", doc)

  Coordinates are points from the top left. Flow starts below the top margin and any header.
  Paragraphs and tables advance the cursor and paginate. Positioned primitives
  leave the cursor in place and may intentionally draw outside the page.

  ## Choosing an output

  Use `render/1` for a binary, `to_iodata/1` to avoid flattening the output,
  or `write!/2` to save a buffered document. For a large report,
  `write_stream!/3` writes completed pages to a temporary file and `stream_to/4`
  sends them directly to a callback. See also `Scribex.Multipart` for object storage.

  Both writers produce unencrypted, unsigned files. See
  [document security](readme.html#document-security) before distributing sensitive reports.

      iex> doc = Scribex.new() |> Scribex.paragraph("Hello")
      iex> pdf = Scribex.render(doc)
      iex> String.starts_with?(pdf, "%PDF-1.4")
      true
      iex> IO.iodata_to_binary(Scribex.to_iodata(doc)) == pdf
      true

  ## Data and errors

  Use UTF-8 text. Built-in fonts use WinAnsi. For additional characters,
  register a static TrueType font with `register_font/4`. See `paragraph/3`
  for bidirectional layout and `register_font/4` for OpenType shaping. Image and font
  arguments are file contents. Supply trusted input files.

  Each call returns a new document. Always use the returned value. Invalid
  layout options and missing glyphs raise `ArgumentError`. Some checks,
  including unresolved links and repeating regions, run during finalization.
  Exceptions from builders, drawing callbacks and row streams propagate.
  """
  @moduledoc groups: [
               "Documents and pages",
               "Text and tables",
               "Flow layout",
               "Drawing",
               "Navigation",
               "Interactive documents",
               "Output"
             ]

  alias Scribex.{
    Columns,
    Component,
    Container,
    Debug,
    Font,
    Graphics,
    Image,
    Interactive,
    Layout,
    Navigation,
    Page,
    PDFA,
    Tagging,
    Theme,
    TrueType,
    Writer
  }

  # The opaque document carries layout, resources and output state across calls.
  # credo:disable-for-next-line Credo.Check.Warning.StructFieldAmount
  defstruct width: 595.28,
            height: 841.89,
            left: 48,
            top: 48,
            header: {0, nil},
            footer: {0, nil},
            cursor: 48,
            group: nil,
            columns: nil,
            layouts: [],
            initial_layout: nil,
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
            attachments: %{},
            attachment_bytes: 0,
            components: %{},
            component_refs: nil,
            opacities: %{},
            shadings: %{},
            gradient_strokes: %{},
            used: %{},
            debug: false,
            tagged: false,
            pdfa: false,
            pdfua: false,
            form_font: :helvetica,
            lang: nil,
            compress: true,
            theme: Theme.new([]),
            page_numbers: false,
            title: "",
            author: ""

  @typedoc "Document state. Use the public functions to inspect and update it."
  @opaque t :: %__MODULE__{}
  @typedoc "A buffered document or plain UTF-8 text for the shorthand output functions."
  @type source :: t() | String.t()
  @typedoc "A callback that returns the updated column document."
  @type column_builder :: (t() -> t())
  @typedoc "An absolute URI, a #name or named destination, or a one-based physical page."
  @type link :: String.t() | {:dest, String.t()} | {:page, pos_integer()}
  @typedoc "A string or a styled run inside a paragraph or table cell."
  @type span ::
          String.t()
          | {String.t(),
             [
               style: atom(),
               font: atom(),
               color: atom() | String.t() | {byte(), byte(), byte()},
               link: link(),
               fallback: [atom()],
               kerning: boolean(),
               character_spacing: number(),
               script: :normal | :superscript | :subscript,
               underline: boolean(),
               strikethrough: boolean()
             ]}
  @typedoc "A column width in points, an automatically measured width or a proportional share."
  @type column_width :: number() | :auto | {:flex, number()}
  @typedoc "A cell value, optionally paired with cell layout options. Lists may contain inline spans."
  @type cell ::
          String.Chars.t()
          | [span()]
          | nested_table()
          | {String.Chars.t() | [span()] | nested_table(), keyword()}
  @typedoc "A table to place in a body cell. See `nested_table/3`."
  @opaque nested_table :: {:nested_table, [column(), ...], Enumerable.t(), keyword()}
  @typedoc "Returns style options for a body value and its one-based row and column."
  @type cell_style :: (term(), pos_integer(), pos_integer() -> keyword())
  @typedoc "Column label, width and optional alignment."
  @type column ::
          {cell(), column_width()} | {cell(), column_width(), :left | :center | :right | :justify}
  @typedoc "One absolute path operation in top-left page coordinates."
  @type path_command ::
          {:move_to, number(), number()}
          | {:line_to, number(), number()}
          | {:curve_to, number(), number(), number(), number(), number(), number()}
          | :close
  @typedoc "A clipping outline expressed as a geometric primitive or a nonempty path."
  @type clip_shape ::
          {:rect, number(), number(), number(), number()}
          | {:rounded_rect, number(), number(), number(), number(), number()}
          | {:circle, number(), number(), number()}
          | {:ellipse, number(), number(), number(), number()}
          | [path_command(), ...]
  @type_keys [:direction | Scribex.Typography.keys()]
  @style_keys [:style | Theme.keys()]
  @paragraph_keys [
    :tag,
    :id,
    :bookmark,
    :level,
    :width,
    :keep_together,
    :keep_with_next,
    :orphans,
    :widows | @style_keys
  ]

  @doc group: "Documents and pages"
  @doc """
  Start a document. Options include `:size` (`:a4`, `:letter`, `:a4_landscape`,
  `:letter_landscape` or `{width, height}`), `:orientation` (`:portrait` or
  `:landscape`), `:margin` (points or `{horizontal, vertical}`),
  `:title`, `:author`, `:compress`, `:page_numbers`, `:header` and `:footer`.

  Set `debug: true` to draw printable guides around margins, regions, text,
  cells and gaps. Red outlines flag text overflow. This defaults to `false`.
  See [layout debugging](readme.html#layout-debugging) for limits.

      iex> doc = Scribex.new(debug: true) |> Scribex.paragraph("Draft")
      iex> String.starts_with?(Scribex.render(doc), "%PDF-")
      true

  Set `tagged: true` to write PDF 1.5 with a logical structure tree for
  paragraphs, headings, tables and described figures. The default is
  untagged PDF 1.4. Supply an optional document language with `lang: "en-GB"`.
  See [tagged PDFs](readme.html#tagged-pdfs) for reading order and limits.

      iex> doc = Scribex.new(tagged: true, lang: "en")
      iex> doc = Scribex.paragraph(doc, "Inventory", tag: :h1, style: :heading)
      iex> Scribex.render(doc) =~ "/StructTreeRoot"
      true

  Set `pdfua: :ua1` to target PDF/UA-1 (PDF 1.7). This enables tagging
  and requires `:lang`, a nonblank `:title` and embedded TrueType fonts.
  Use `:form_font` to select a registered font for text and select fields.
  Check the finished file and its reading order as described in
  [accessible forms](readme.html#accessible-forms-and-pdf-ua-1).

      iex> doc = Scribex.new(pdfua: :ua1, lang: "en", title: "Registration", form_font: :body)
      iex> doc = Scribex.register_font(doc, :body, File.read!("examples/DejaVuSans-subset.ttf"))
      iex> doc = Scribex.text_field(doc, 48, 80, "name", label: "Full name")
      iex> Scribex.render(doc) =~ "/S /Form"
      true

  Set `pdfa: :a2b` or `pdfa: :a3b` to target PDF/A-2b or PDF/A-3b (PDF 1.7),
  with or without tagging. The default is `false`. Use registered TrueType
  fonts for all text, including page numbers. Built-in fonts raise at
  finalization. Both profiles reject forms and notes. Only PDF/A-3b allows
  associated files via `attach_file/4`. See [archival PDFs](readme.html#archival-pdfs).

      iex> bytes = File.read!("examples/DejaVuSans-subset.ttf")
      iex> doc = Scribex.new(pdfa: :a2b) |> Scribex.register_font(:body, bytes)
      iex> pdf = doc |> Scribex.paragraph("Record", font: :body) |> Scribex.render()
      iex> String.starts_with?(pdf, "%PDF-1.7")
      true

  Pass a `:theme` keyword list with `:colors` (hex strings or RGB tuples),
  `:spacing` (nonnegative points) and `:styles` (text options). Each section
  is a keyword list with unique atom names. Refer to a color or gap by name
  and select a text style with `:style`. Without a selection the usual defaults
  apply. The presets are `:heading` (22 pt Helvetica Bold), `:body` (11 pt
  Helvetica) and `:caption` (9 pt Helvetica in `#526473`).

  A definition replaces any preset of the same name. Use `extends: :parent`
  to inherit another style. Local options override inherited values and
  explicit call options win. Styles accept font, size, leading, color,
  alignment and the typography options of `paragraph/3`. Font keys are
  looked up when used, so registered fonts work too. Missing names and
  circular inheritance raise `ArgumentError`.

  Palette names work in all color options. Spacing names work for margins,
  column gaps, table and cell padding, leading, contents indentation,
  `:keep_with_next`, `space/2`, `ensure_space/2` and `flow_block/3`.
  Use `color/2` and `spacing/2` to look up values for custom drawing.

      iex> theme = [colors: [brand: "#196354"], spacing: [sm: 6],
      ...>          styles: [title: [extends: :heading, color: :brand, leading: 28]]]
      iex> doc = Scribex.new(theme: theme, size: :letter, margin: 36)
      iex> doc = doc |> Scribex.paragraph("Invoice", style: :title) |> Scribex.space(:sm)
      iex> Scribex.remaining_height(doc)
      686

  Set either `:header` or `:footer` to `{height, fn page, x, y -> ... end}`.
  The callback receives the region's top-left corner in points. Return the page
  after drawing with positioned primitives such as `text/5` or `image/5`.
  Each callback runs once per distinct page geometry at render time. Its drawing
  is clipped to the reserved region and repeated on matching pages. Override
  the first body page with `first_page: [header: {height, draw}, footer: nil]`.
  Contents pages use the initial size, margins and regular regions.

  Set `page_numbers: true` for current and total page counts or supply a keyword
  list with `:format`, `:align`, `:position` (`:top` or `:bottom`), `:font`, `:size`
  and `:color`. The format accepts a template such as `"Page {page} of {total}"`
  or a function of the two counts returning a string or `nil` to skip a page.
  The vertical margin must be at least 20 points and twice the number font size.

  Set `table_of_contents: true` to prepend linked contents pages based on the
  bookmarks. Pass a keyword list to customize `:title`, `:font`, `:fallback`, `:size`,
  `:leading`, `:color` and `:indent`. Both page numbers and contents accept
  `:style`, `:fallback` and `:direction` (see `paragraph/3`).

      iex> page = Scribex.new(size: :letter, margin: {36, 24})
      iex> Scribex.content_width(page)
      540
      iex> Scribex.remaining_height(page)
      744
  """
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    unless Keyword.keyword?(opts),
      do: raise(ArgumentError, "document options must be a keyword list")

    opts =
      document_options!(opts,
        theme: [],
        size: :a4,
        orientation: :as_given,
        first_page: [],
        margin: 48,
        title: "",
        author: "",
        debug: false,
        tagged: opts[:pdfua] == :ua1,
        pdfa: false,
        pdfua: false,
        form_font: :helvetica,
        lang: nil,
        compress: true,
        header: nil,
        footer: nil,
        table_of_contents: false,
        page_numbers: false
      )

    unless is_boolean(opts[:debug]), do: raise(ArgumentError, "debug must be boolean")
    unless is_boolean(opts[:compress]), do: raise(ArgumentError, "compress must be boolean")

    unless is_list(opts[:first_page]),
      do: raise(ArgumentError, "first_page must be a keyword list")

    for key <- [:title, :author] do
      unless is_binary(opts[key]) and String.valid?(opts[key]),
        do: raise(ArgumentError, "#{key} must be UTF-8")
    end

    PDFA.validate!(opts[:pdfa], opts)
    Tagging.validate!(opts[:tagged], opts[:lang])
    Tagging.validate_profile!(opts[:pdfua], opts)

    unless is_atom(opts[:form_font]) and opts[:form_font] not in [nil, true, false] and
             (opts[:form_font] == :helvetica or not Font.standard?(opts[:form_font])),
           do: raise(ArgumentError, "form_font must be :helvetica or a registered TrueType key")

    theme = Theme.new(opts[:theme])

    %__MODULE__{
      theme: theme,
      debug: opts[:debug],
      tagged: opts[:tagged],
      pdfa: opts[:pdfa],
      pdfua: opts[:pdfua],
      form_font: opts[:form_font],
      lang: opts[:lang],
      table_of_contents: Navigation.contents_options(opts[:table_of_contents], theme),
      title: opts[:title],
      author: opts[:author],
      page_numbers: Page.numbers(opts[:page_numbers], theme),
      compress: opts[:compress]
    }
    |> Page.init(opts)
  end

  # Keyword.validate! includes the entire input in errors, potentially logging
  # credentials passed to unsupported options alongside document metadata.
  defp document_options!(opts, defaults) do
    case Keyword.validate(opts, defaults) do
      {:ok, validated} ->
        validated

      {:error, keys} ->
        raise ArgumentError, "unknown or duplicate document options: #{inspect(keys)}"
    end
  end

  @doc group: "Documents and pages"
  @doc """
  Return the original color value for a palette name. Unknown names raise `ArgumentError`.

      iex> Scribex.color(Scribex.new(theme: [colors: [ink: "#112233"]]), :ink)
      "#112233"
  """
  @spec color(t(), atom()) :: String.t() | {byte(), byte(), byte()}
  def color(doc, name) when is_atom(name), do: Theme.color(doc.theme, name)

  @doc group: "Documents and pages"
  @doc """
  Return a named spacing value in points for layout calculations. Unknown names raise `ArgumentError`.

      iex> Scribex.spacing(Scribex.new(theme: [spacing: [small: 4]]), :small)
      4
  """
  @spec spacing(t(), atom()) :: number()
  def spacing(doc, name) when is_atom(name), do: Theme.points(doc.theme, name)

  @doc group: "Text and tables"
  @doc """
  Register a static TrueType font. Used fonts are subset at render time unless
  their embedding flags forbid it. Set `subset: false` to embed the full font.

  The default `shaping: :basic` preserves existing layout. Use `shaping: :opentype`
  with `direction: :auto`, `:ltr` or `:rtl` on text to try Arabic joining and
  mark attachment or Devanagari vowel reordering and conjuncts. This prototype
  requires a supported GSUB feature in the default language of `arab` or
  `dev2`. Other scripts and unsupported lookups are skipped. Keep each
  syllable in one style and font. See the README for limits.

      iex> bytes = File.read!("examples/NotoSansDevanagari-subset.ttf")
      iex> doc = Scribex.new() |> Scribex.register_font(:hi, bytes, shaping: :opentype)
      iex> Scribex.measure(doc, "क्षि", font: :hi, direction: :auto, size: 20)
      19.42
  """
  @spec register_font(t(), atom(), binary()) :: t()
  @spec register_font(t(), atom(), binary(), keyword()) :: t()
  def register_font(doc, key, data, opts \\ []) when is_atom(key) and is_binary(data) do
    if Font.standard?(key) or Map.has_key?(doc.fonts, key),
      do: raise(ArgumentError, "font already registered: #{key}")

    opts = Keyword.validate!(opts, subset: true, shaping: :basic)
    subset = opts[:subset]

    unless opts[:shaping] in [:basic, :opentype],
      do: raise(ArgumentError, "shaping must be :basic or :opentype")

    unless is_boolean(subset), do: raise(ArgumentError, "subset must be a boolean")
    font = TrueType.parse!(data)

    font =
      if opts[:shaping] == :opentype do
        plans = TrueType.OpenType.parse(font.tables)

        if plans == %{},
          do: raise(ArgumentError, "OpenType shaping requires arab or dev2 GSUB features")

        Map.put(font, :opentype, plans)
      else
        font
      end

    font =
      if doc.form_font == key,
        do: Map.put(font, :field_encoding, Font.field_encoding(font)),
        else: font

    %{doc | fonts: Map.put(doc.fonts, key, %{font | subset: subset and font.subset})}
  end

  @doc group: "Documents and pages"
  @doc """
  Start another page, inheriting the current dimensions and margins. Override
  `:size`, `:orientation` or `:margin` to change this and subsequent pages.
  Change geometry outside column blocks.

      iex> doc = Scribex.new(size: :letter) |> Scribex.add_page(orientation: :landscape)
      iex> Scribex.page_size(doc)
      {792, 612}
  """
  @spec add_page(t(), keyword()) :: t()
  def add_page(doc, opts \\ []), do: Layout.new_page(doc, opts)

  @doc group: "Documents and pages"
  @doc "Current physical page width and height in points, including margins."
  @spec page_size(t()) :: {number(), number()}
  def page_size(doc), do: {doc.width, doc.height}

  @doc group: "Flow layout"
  @doc """
  Wraps flowing content in an automatically sized box. The callback runs
  once. A box that fits a fresh body moves intact when necessary. Longer
  boxes start on a fresh body and repeat their frame on each continuation.
  A larger first page can use its remaining space. Use `flow_block/3` for
  artwork that should contribute to the height.

  * `:width` defaults to the available width. Position a narrower box with
    `:align` (`:left`, `:center` or `:right`).
  * `:padding` accepts points, a theme spacing name or a horizontal and
    vertical pair (default 0).
  * `:background` and `:border` accept colors or palette names. The border
    occupies `:border_width` points (default 1) inside the box, before padding.
  * `:radius` accepts points or a spacing name (default 0), capped at half
    the frame's shorter side. Corners do not clip the contents.

      iex> doc = Scribex.new(size: {200, 120}, margin: 10)
      iex> doc = Scribex.container(doc, [padding: 5], &Scribex.space(&1, 20))
      iex> Scribex.remaining_height(doc)
      70
  """
  @spec container(t(), keyword(), column_builder()) :: t()
  def container(doc, opts \\ [], build), do: Container.draw(doc, opts, build)

  @doc group: "Flow layout"
  @doc """
  Places one callback per cell in a single automatically measured row.
  Accepts `container/3` options for the whole row, `:widths` (positive relative
  weights, equal by default), `:gap` (8 points or a spacing name) and
  `:valign` (`:top`, `:middle` or `:bottom`). Multi-page rows use top alignment.
  Like independent columns, the row buffers its cells until all callbacks finish.

      iex> doc = Scribex.new(size: {200, 120}, margin: 10)
      iex> cells = [&Scribex.space(&1, 10), &Scribex.space(&1, 30)]
      iex> Scribex.row(doc, cells, widths: [2, 1]) |> Scribex.remaining_height()
      70
  """
  @spec row(t(), [column_builder()], keyword()) :: t()
  def row(doc, builders, opts \\ []), do: Container.row(doc, builders, opts)

  @doc group: "Flow layout"
  @doc """
  Fills equal-width cells from left to right, one measured row at a time.
  Each row accepts the frame and alignment options of `row/3` except
  `:widths`. The last row keeps its cell widths. The vertical `:row_gap`
  defaults to `:gap` and is omitted at page breaks.

      iex> doc = Scribex.new(size: {200, 120}, margin: 10)
      iex> cells = List.duplicate(&Scribex.space(&1, 10), 3)
      iex> Scribex.grid(doc, 2, cells, gap: 5) |> Scribex.remaining_height()
      75
  """
  @spec grid(t(), pos_integer(), [column_builder()], keyword()) :: t()
  def grid(doc, count, builders, opts \\ []), do: Container.grid(doc, count, builders, opts)

  @doc group: "Flow layout"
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

  @doc group: "Flow layout"
  @doc "Like `columns/3`, with the callback or list of callbacks as the last argument."
  @spec columns(t(), pos_integer() | [number()], keyword(), column_builder() | [column_builder()]) ::
          t()
  def columns(doc, widths, opts, build), do: Columns.draw(doc, widths, opts, build)

  @doc group: "Flow layout"
  @doc "Move to the next continuous column, starting a page after the last column."
  @spec next_column(t()) :: t()
  def next_column(doc), do: Columns.next(doc)

  @doc group: "Interactive documents"
  @doc """
  Place an AcroForm text field at the top-left point `{x, y}`.
  Options are `:width` (180), `:height` (24), font `:size` (11),
  initial WinAnsi `:value` (empty) and tooltip `:label` (the field name).
  Long values are clipped to the field. Field names must be unique across
  all pages and cannot contain periods. Duplicate names fail when written.

  Set `multiline: true` to accept line breaks and wrap text. The default
  height then becomes 64 points. The printed appearance includes complete
  lines that fit, spaced at 1.2 times the font size. The full value (up to
  4,096 UTF-8 bytes) remains editable. CRLF and CR are normalized to LF.

  The default font is Helvetica. Set `:form_font` in `new/1` to use a
  registered TrueType face, required for text fields with `pdfua: :ua1`.
  Tagged files include the field label and follow call order for navigation.

  Fields and notes leave the cursor in place. Use them on a page or in
  `flow_block/3`, outside transforms, clips, components and repeating regions.

      iex> doc = Scribex.new() |> Scribex.text_field(48, 80, "city", value: "Lyon")
      iex> Scribex.render(doc) =~ "/AcroForm"
      true
  """
  @spec text_field(t(), number(), number(), String.t(), keyword()) :: t()
  def text_field(doc, x, y, name, opts \\ []), do: Interactive.text_field(doc, x, y, name, opts)

  @doc group: "Interactive documents"
  @doc """
  Place a single-choice dropdown. Pass 1 to 256 distinct nonblank WinAnsi
  strings (up to 1,024 UTF-8 bytes each). The initial `:value` defaults to
  the first choice. Options `:label`, `:size`, `:width` and `:height`, font
  requirements and placement follow single-line `text_field/5`.

      iex> doc = Scribex.new() |> Scribex.select_field(48, 80, "Floor", ["Ground", "First"])
      iex> Scribex.render(doc) =~ "/FT /Ch"
      true
  """
  @spec select_field(t(), number(), number(), String.t(), [String.t()], keyword()) :: t()
  def select_field(doc, x, y, name, choices, opts \\ []),
    do: Interactive.select_field(doc, x, y, name, choices, opts)

  @doc group: "Interactive documents"
  @doc """
  Place 2 to 64 radio buttons in a vertical group with one field name.
  Each choice is a value or a `{value, label}` pair. Use unique values of
  1 to 127 ASCII letters, digits, underscores or hyphens, excluding `Off`.
  Supply distinct nonblank option labels up to 1,024 UTF-8 bytes.

  Supply a group `:label` and draw visible labels with `text/5`. Each
  button's tooltip combines the group and option labels. Omit `:value`
  for no initial selection. The first button starts at `{x, y}`. Buttons
  have `:size` 16 by default and `:spacing` points between their tops
  (default size plus 8, minimum size). Placement follows `text_field/5`.

      iex> doc = Scribex.new() |> Scribex.radio_group(48, 80, "Visit", ["AM", "PM"], value: "AM")
      iex> Scribex.render(doc) =~ "/AS /AM"
      true
  """
  @spec radio_group(
          t(),
          number(),
          number(),
          String.t(),
          [String.t() | {String.t(), String.t()}],
          keyword()
        ) :: t()
  def radio_group(doc, x, y, name, choices, opts \\ []),
    do: Interactive.radio_group(doc, x, y, name, choices, opts)

  @doc group: "Interactive documents"
  @doc """
  Place a square AcroForm checkbox. Options are `:size` (16 points),
  `:checked` (false) and tooltip `:label` (the field name).
  Names and placement follow `text_field/5`. The two states are Yes and Off.

      iex> doc = Scribex.new() |> Scribex.checkbox(48, 120, "receipt", checked: true)
      iex> Scribex.render(doc) =~ "/AS /Yes"
      true
  """
  @spec checkbox(t(), number(), number(), String.t(), keyword()) :: t()
  def checkbox(doc, x, y, name, opts \\ []), do: Interactive.checkbox(doc, x, y, name, opts)

  @doc group: "Interactive documents"
  @doc """
  Add a closed sticky note annotation with UTF-8 contents and optional `:title`.
  Readers control the appearance of the 18-point icon. See `text_field/5` for placement.

      iex> doc = Scribex.new() |> Scribex.note(48, 48, "Use your billing address.", title: "Tip")
      iex> Scribex.render(doc) =~ "/Subtype /Text"
      true
  """
  @spec note(t(), number(), number(), String.t(), keyword()) :: t()
  def note(doc, x, y, contents, opts \\ []), do: Interactive.note(doc, x, y, contents, opts)

  @doc group: "Interactive documents"
  @doc """
  Embed binary contents in the document's attachments list under a unique
  ASCII filename. Set `:mime_type` to a type without parameters (default
  `application/octet-stream`). Both writers retain up to 256 attachments
  totaling at most 32 MiB until finalization. Supply trusted contents.

  PDF/A-2b rejects attachments. With `pdfa: :a3b`, each file is associated
  with the document. Supply both `:mime_type` and `:relationship` (one of
  `:source`, `:data`, `:alternative`, `:supplement` or `:unspecified`). Optionally
  provide `:modified_at` as a UTC `DateTime` for the file modification date.

  Set `factur_x: :minimum` on `factur-x.xml` with `mime_type: "text/xml"` and
  `relationship: :data` to declare the Factur-X MINIMUM profile in XMP.
  The caller supplies validated XML and matching visible invoice content.
  Scribex embeds the bytes unchanged and does not parse the XML.

      iex> doc = Scribex.new(pdfa: :a3b)
      iex> doc = Scribex.attach_file(doc, "items.csv", "qty", mime_type: "text/csv", relationship: :source)
      iex> Scribex.render(doc) =~ "/AFRelationship /Source"
      true

      iex> doc = Scribex.new() |> Scribex.attach_file("items.csv", "qty\\n2\\n", mime_type: "text/csv")
      iex> Scribex.render(doc) =~ "/EmbeddedFiles"
      true
  """
  @spec attach_file(t(), String.t(), binary(), keyword()) :: t()
  def attach_file(doc, name, data, opts \\ []), do: Interactive.attach_file(doc, name, data, opts)

  @doc group: "Navigation"
  @doc "Name the current flow position for internal links. IDs must be unique UTF-8 strings."
  @spec destination(t(), String.t()) :: t()
  def destination(doc, id), do: Navigation.place(doc, Navigation.entry(nil, id: id))

  @doc group: "Navigation"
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

  @doc group: "Flow layout"
  @doc "Usable width in points of the current column or page body."
  @spec content_width(t()) :: number()
  def content_width(doc), do: Layout.width(doc)

  @doc group: "Flow layout"
  @doc "Points available below the cursor, above the footer and bottom margin."
  @spec remaining_height(t()) :: number()
  def remaining_height(doc), do: max(0, Layout.remaining(doc))

  @doc group: "Flow layout"
  @doc "Advance to the next suitable column or page if fewer than the requested points remain."
  @spec ensure_space(t(), number() | atom()) :: t()
  def ensure_space(doc, name) when is_atom(name), do: ensure_space(doc, spacing(doc, name))

  def ensure_space(doc, height) when is_number(height) and height >= 0 do
    Layout.check_height!(doc, height, "space exceeds the page body")

    Layout.ensure_room(doc, height)
  end

  def ensure_space(_, _), do: raise(ArgumentError, "space must be nonnegative")

  @doc group: "Flow layout"
  @doc "Advance by points or a named theme gap, moving the entire gap to a fresh column or page if necessary."
  @spec space(t(), number() | atom()) :: t()
  def space(doc, height) do
    height = Theme.points(doc.theme, height)
    page = doc |> ensure_space(height) |> Debug.space(height)
    %{page | cursor: page.cursor + height}
  end

  @doc group: "Flow layout"
  @doc """
  Lay out a group of flow elements once and place it on one page. Use
  `flow_block/3` for graphics relative to the group. A page break or a group
  taller than the page body raises `ArgumentError`.
  """
  @spec keep_together(t(), (t() -> t())) :: t()
  def keep_together(doc, build) when is_function(build, 1), do: Layout.keep_together(doc, build)

  @doc group: "Flow layout"
  @doc """
  Reserve a block of the given height, starting a fresh page if necessary.
  The callback receives the document and the top-left coordinates in points.
  Return the document after using positioned drawing functions inside the block.
  The next flow element starts immediately below the reserved area.
  """
  @spec flow_block(t(), number() | atom(), (t(), number(), number() -> t())) :: t()
  def flow_block(doc, height, draw) when is_function(draw, 3),
    do: Layout.flow_block(doc, Theme.points(doc.theme, height), draw)

  @doc group: "Drawing"
  @doc """
  Register a reusable PDF Form XObject. The callback draws once on a local
  canvas with its top-left corner at (0, 0). The component bounds clip the
  drawing. Previously registered components can be placed inside it.
  """
  @spec register_component(t(), atom() | String.t(), {number(), number()}, (t() -> t())) :: t()
  def register_component(doc, key, size, draw), do: Component.register(doc, key, size, draw)

  @doc group: "Drawing"
  @doc """
  Draw a registered component at the given top-left point. An optional
  `:width` scales the component proportionally. Leaves the flow cursor in place.
  Use `:alt` as in `image/6` to describe the whole placement in tagged PDFs.
  """
  @spec component(t(), number(), number(), atom() | String.t(), keyword()) :: t()
  def component(doc, x, y, key, opts \\ []),
    do: Tagging.figure(doc, opts, &Component.place(&1, x, y, key, &2))

  @doc group: "Text and tables"
  @doc """
  Flow a string or a list of inline spans as one paragraph. Spans are strings or
  `{text, options}` pairs with optional `:font`, `:color` and `:link`. A link can
  be an absolute URI, `"#section"`, `{:dest, "section"}` or `{:page, 2}`. Each span
  inherits the paragraph style. An entire grapheme uses the style of its start.

  Set `:style` to a preset or named theme style. Spans can select their own
  style, using only inline options (size, leading and alignment stay with
  the paragraph). Explicit span options take precedence.

  In tagged PDFs the default role is `:p`, or `:h1` for `style: :heading`.
  Override it with `:tag` set to `:p`, `:h1` through `:h6` or `:artifact` for
  decorative text. Tags have no effect on appearance or measurement.

  Paragraphs and spans accept an ordered `:fallback` list of font keys,
  `kerning: true`, `:character_spacing` in points, `underline: true`,
  `strikethrough: true` and `:script` (`:normal`, `:superscript` or `:subscript`).
  Fallback prefers a single font for a whole grapheme, trying NFC first
  and then canonical decomposition. Wrapping and tracking leave graphemes intact.

  Set `hyphenation: "en-US"` (or `"en"`) to allow US English breaks in
  words of 5–64 ASCII letters. The default is `false`. This applies across
  inline spans. Only selected breaks insert a visible hyphen, which can
  appear in extracted text. See [hyphenation](readme.html#hyphenation).

      iex> opts = [width: 54, font: :courier, size: 10, leading: 12, hyphenation: "en-US"]
      iex> Scribex.measure_paragraph(Scribex.new(), "An extraordinary", opts)
      %{height: 24, line_count: 2}

  Set `:direction` to `:auto` for the first strong letter's direction, or
  choose `:ltr` or `:rtl`. All three reorder mixed Latin, Hebrew and Arabic
  runs after wrapping. The default `:logical` preserves logical order without
  shaping. Spans inherit direction. Alignment remains independent.

  Basic Arabic shaping requires a TrueType font covering Arabic Presentation
  Forms-B. Connected sequences stay together. Lam-alef uses the first letter's
  style. Explicit bidi embeddings, overrides, isolates and join controls are
  unsupported. See `register_font/4` for opt-in OpenType shaping of Arabic
  and Devanagari. The default `:logical` direction bypasses both shapers.

      iex> doc = Scribex.new() |> Scribex.paragraph("Flight 210", direction: :auto)
      iex> Scribex.measure(doc, "210", direction: :rtl, font: :courier, size: 10)
      18.0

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
    Layout.paragraph(doc, text, paragraph_options(doc, opts))
  end

  @doc group: "Text and tables"
  @doc """
  Measure wrapped text without drawing. Height is line count times leading,
  excluding unused space at page breaks. Accepts the same text and options as `paragraph/3`.
  """
  @spec measure_paragraph(t(), String.t() | [span()], keyword()) ::
          %{line_count: pos_integer(), height: number()}
  def measure_paragraph(doc, text, opts \\ []) when is_binary(text) or is_list(text) do
    Layout.measure_paragraph(doc, text, paragraph_options(doc, opts))
  end

  defp paragraph_options(doc, opts) do
    opts = Keyword.validate!(opts, @paragraph_keys)
    Theme.options(doc.theme, Keyword.put(opts, :tag, Tagging.role!(opts)))
  end

  @doc group: "Text and tables"
  @doc """
  Measure a single line in points with the same `:style` as `text/5`, including font fallback, kerning,
  `:direction`, character spacing and script scaling. Measurement leaves the document unchanged.

      iex> Scribex.measure(Scribex.new(), "ABC", font: :courier, size: 10, character_spacing: 1)
      20.0
  """
  @spec measure(t(), String.t(), keyword()) :: number()
  def measure(doc, text, opts \\ []) do
    opts = Keyword.validate!(opts, [:style, :font, :size | @type_keys])
    style = Layout.style(doc, Theme.options(doc.theme, opts))
    text |> Layout.single_line(style) |> Layout.advance(style.size)
  end

  @doc group: "Drawing"
  @doc """
  Transform positioned drawing inside a callback. Scale first, rotate clockwise
  in degrees around `:origin` (default `{0, 0}`), then apply `:translate`.
  `:scale` accepts a number or an `{x, y}` pair. Negative scales reflect the drawing.
  Supply a one-argument callback as the last argument or under `:do`.
  """
  @spec transform(t(), keyword(), (t() -> t())) :: t()
  def transform(doc, opts, draw), do: Graphics.transform(doc, opts, draw)

  @doc group: "Drawing"
  @doc "Keyword form of `transform/3`."
  @spec transform(t(), keyword()) :: t()
  def transform(doc, opts) do
    {draw, opts} = Keyword.pop(opts, :do)
    transform(doc, opts, draw)
  end

  @doc group: "Drawing"
  @doc """
  Clip positioned drawing to a path command list, `{:rect, x, y, w, h}`,
  `{:rounded_rect, x, y, w, h, radius}`, `{:circle, x, y, radius}`, or
  `{:ellipse, x, y, rx, ry}`. Nested clips intersect.
  """
  @spec clip(t(), clip_shape(), (t() -> t())) :: t()
  def clip(doc, path, draw), do: Graphics.clip(doc, path, draw)

  @doc group: "Text and tables"
  @doc """
  Draw a line with its baseline at y. For centered or right alignment, x is the
  anchor. Accepts `:style`, `:opacity` from 0 to 1 and the typography options of `paragraph/3`.
  Set `:direction` and `:tag` as in `paragraph/3`. Justification requires wrapped text.
  Reading order follows the order of calls, including positioned text.
  """
  @spec text(t(), number(), number(), String.t(), keyword()) :: t()
  def text(doc, x, y, text, opts \\ []) when is_number(x) and is_number(y) do
    opts =
      Keyword.validate!(opts, [:tag, :style, :font, :size, :color, :align, :opacity | @type_keys])

    style = Layout.style(doc, Theme.options(doc.theme, opts))

    path = Tagging.text(doc, Tagging.role!(opts))
    if style.align == :justify, do: raise(ArgumentError, "justification needs a paragraph width")

    line = Layout.single_line(text, style)
    Layout.draw_text_line(doc, line, Map.put(style, :structure, path), x, y, 0, opts)
  end

  @doc group: "Drawing"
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
        Theme.ink(doc.theme, opts[:color]),
        Layout.positive!(opts[:width], :width),
        opts[:dash]
      )
    end)
  end

  @doc group: "Drawing"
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

  @doc group: "Drawing"
  @doc "Draw a rectangle with circular corners. Radius must fit within half the shorter side."
  @spec rounded_rect(t(), number(), number(), number(), number(), number(), keyword()) :: t()
  def rounded_rect(doc, x, y, w, h, radius, opts \\ []) do
    paint_shape(doc, Graphics.path(doc, {:rounded_rect, x, y, w, h, radius}), opts)
  end

  @doc group: "Drawing"
  @doc "Draw an ellipse centered at (cx, cy) with horizontal and vertical radii."
  @spec ellipse(t(), number(), number(), number(), number(), keyword()) :: t()
  def ellipse(doc, cx, cy, rx, ry, opts \\ []) do
    paint_shape(doc, Graphics.path(doc, {:ellipse, cx, cy, rx, ry}), opts)
  end

  @doc group: "Drawing"
  @doc "Draw a circle centered at (cx, cy) with a positive radius in points. Accepts the same options as `rect/6`."
  @spec circle(t(), number(), number(), number(), keyword()) :: t()
  def circle(doc, cx, cy, radius, opts \\ []) do
    ellipse(doc, cx, cy, radius, radius, opts)
  end

  @doc group: "Drawing"
  @doc "Draw a closed polygon through at least three {x, y} points in order. Accepts the same options as `rect/6`."
  @spec polygon(t(), [{number(), number()}], keyword()) :: t()
  def polygon(doc, vertices, opts \\ []) do
    paint_shape(doc, Layout.polygon_path(doc, vertices), opts)
  end

  @doc group: "Drawing"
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
        opts[:stroke] -> Theme.ink(doc.theme, opts[:stroke])
        fill -> nil
        true -> Layout.color("#18232C")
      end

    weight = Layout.positive!(Keyword.get(opts, :line_width, 1), :line_width)

    Graphics.opacity(doc, opts, fn page ->
      Layout.paint(page, path, fill, stroke, weight, opts[:dash])
    end)
  end

  @doc group: "Drawing"
  @doc """
  Draw a vector Code 128 barcode at the top-left (x, y). Accepts ASCII data or
  a precomputed `Scribex.Code128` symbol. The width is the symbol's module
  count times `:module_width` (default 1.2 pt). Height defaults to 40 pt.
  Both quiet zones are included in the painted white background.
  Use `:alt` as in `image/6` to describe the barcode in tagged PDFs.
  """
  @spec code128(t(), number(), number(), binary() | Scribex.Code128.t(), keyword()) :: t()
  def code128(doc, x, y, data, opts \\ []) when is_number(x) and is_number(y) do
    symbol =
      case data do
        %Scribex.Code128{} -> data
        _ -> Scribex.Code128.encode!(data)
      end

    Tagging.figure(doc, opts, &Scribex.Code128.draw(&1, x, y, symbol, &2))
  end

  @doc group: "Drawing"
  @doc """
  Draw a vector QR Code at the top-left (x, y), including a white margin of
  four modules on each side. Accepts a binary or a precomputed QRCode symbol.
  Set `:module_size` in points (default 3). For a binary payload you may also
  pass `:error_correction` and `:version` as in `Scribex.QRCode.encode!/2`.
  Use `:alt` as in `image/6` to describe the code in tagged PDFs.
  """
  @spec qr_code(t(), number(), number(), binary() | Scribex.QRCode.t(), keyword()) :: t()
  def qr_code(doc, x, y, data, opts \\ []) when is_number(x) and is_number(y) do
    Tagging.figure(doc, opts, fn doc, opts ->
      case data do
        %Scribex.QRCode{} = symbol ->
          Scribex.QRCode.draw(doc, x, y, symbol, opts)

        data when is_binary(data) ->
          {drawing, encoding} = Keyword.split(opts, [:module_size])
          Scribex.QRCode.draw(doc, x, y, Scribex.QRCode.encode!(data, encoding), drawing)
      end
    end)
  end

  @doc group: "Drawing"
  @doc """
  Place JPEG or PNG bytes at the top-left point `{x, y}` with the given width
  in points. The height follows the image's aspect ratio. See `image/6` for
  EXIF orientation, fitting, cropping and rounded corners.
  """
  @spec image(t(), number(), number(), binary(), number()) :: t()
  def image(doc, x, y, bytes, width), do: image(doc, x, y, bytes, width, [])

  @doc group: "Drawing"
  @doc """
  Place an image without moving the cursor. Supply `:height` in points to
  fit the image into a box of the given width and height at `{x, y}`.

  * `:exif_orientation` defaults to `false`. Set it to `true` to apply the
    primary EXIF rotation or reflection before sizing, fitting and cropping.
    All eight orientations are supported for JPEG (APP1 before the first
    scan) and PNG (eXIf). Missing or invalid orientation data leaves the
    image as stored. You can use this option without `:height`.
  * `:fit` defaults to `:contain`, which shows the entire image. Use `:cover`
    to fill the box and clip the overflow. Both preserve the aspect ratio.
  * `:align` (`:left`, `:center`, `:right`) and `:valign` (`:top`, `:middle`,
    `:bottom`) position the image or select the part to keep. Defaults are
    `:center` and `:middle`. Fitting and alignment require `:height`.
  * `:radius` rounds the visible image, even without `:height`. Supply
    nonnegative points or a theme spacing name. The default is zero and
    the maximum is half the shorter visible side. Larger values are capped.
  * `:alt` provides alternative text for this placement in a tagged PDF.
    Supply a nonblank UTF-8 description up to 8192 bytes. Omit it or use
    `alt: ""` for decoration. See [tagged PDFs](readme.html#tagged-pdfs).

  PNG transparency is preserved. The complete image is embedded once and
  shared across orientations and crops. JPEG bytes retain their metadata.

  JPEGs may use 8-bit grayscale or RGB. Four-component JPEGs must use
  Adobe's inverted samples and have one Adobe APP14 marker before the
  first scan, with transform 0 (CMYK) or 2 (YCCK). Scribex embeds these
  as DeviceCMYK without profile conversion. For PDF/A, convert them to
  sRGB before placement.

      iex> bytes = File.read!("assets/scribex.png")
      iex> doc = Scribex.new()
      iex> opts = [exif_orientation: true, height: 120, fit: :cover, radius: 12]
      iex> fitted = Scribex.image(doc, 48, 48, bytes, 120, opts)
      iex> Scribex.remaining_height(fitted) == Scribex.remaining_height(doc)
      true
  """
  @spec image(t(), number(), number(), binary(), number(), keyword()) :: t()
  def image(doc, x, y, bytes, width, opts)
      when is_number(x) and is_number(y) and is_binary(bytes) do
    Tagging.figure(doc, opts, &Image.draw(&1, x, y, bytes, width, &2))
  end

  @doc group: "Drawing"
  @doc """
  Draw a small SVG logo or icon as PDF vectors at the top-left point
  `{x, y}`. The width is in points. The flow cursor stays in place.

  Use a `viewBox` or positive numeric SVG width and height. The options from
  `image/6` apply except `:exif_orientation`. Set `:color` to an RGB color
  or a theme name to replace `currentColor` (default black).

  Supports groups, basic shapes and paths with lines and Bézier curves.
  Use `stroke-dasharray` for up to 64 unitless dash and gap lengths and
  `stroke-dashoffset` for a signed start offset. Both inherit from groups.
  Use `stroke-dasharray="none"` for a solid stroke.
  Define `clipPath`, `linearGradient` and `radialGradient` inside a root
  `defs` block. Use `clip-path="url(#window)"` on a group or shape and
  `fill="url(#sky)"` or `stroke="url(#sky)"` for a gradient. Each stop can
  set its own `stop-opacity`. For horizontal or vertical lines, set
  `gradientUnits="userSpaceOnUse"`. References are local to this SVG.
  See the [SVG subset](readme.html#svg-logos-and-icons) for syntax and limits.
  Unsupported features including text, CSS, arcs, external references and embedded
  images raise `ArgumentError`. Input is limited to 256 KiB.

      iex> svg = ~s(<svg viewBox="0 0 24 24"><path fill="currentColor" d="M12 2L22 22H2Z"/></svg>)
      iex> doc = Scribex.svg(Scribex.new(), 48, 48, svg, 36, color: "#D94820")
      iex> Scribex.render(doc) |> String.starts_with?("%PDF-")
      true
  """
  @spec svg(t(), number(), number(), binary(), number(), keyword()) :: t()
  def svg(doc, x, y, bytes, width, opts \\ []) do
    Tagging.figure(doc, opts, &Scribex.SVG.draw(&1, x, y, bytes, width, &2))
  end

  @doc group: "Drawing"
  @doc """
  Draw a vector chart at the top-left point `{x, y}` without moving the cursor.
  Supply `:width` and `:height` in points, including the legend and axes.
  Use `flow_block/3` to reserve the height in flowing content.

  Pass a nonempty list of `{label, value}` pairs. Bar, line and area charts
  also accept `{series_name, values}` pairs with a shared `:categories` list.
  Provide one number per category in order. Bars are grouped, lines and
  translucent areas overlap. The scale always includes zero. Pie and donut
  charts require nonnegative values with a positive total.

  * `:alt` describes the whole chart in tagged PDFs, as in `image/6`.
  * `:colors` is a cycling palette of 1–32 RGB colors or theme names,
    one per series or slice. The default palette has six colors.
  * `:style` selects a theme text style (default `:caption`). The chart sets
    alignment and chooses contrasting text for slice percentages.
  * `:labels` shows category names or rounded slice percentages where they
    fit (default `true`). `:legend` shows the color key for named series
    and slices (default `true` for those inputs, unavailable otherwise).
  * For bar, line and area charts, `:axes` shows the numeric scale and
    horizontal grid (default `true`). `:grid_color` defaults to `"#CCD6DA"`.

  See [native vector charts](readme.html#native-vector-charts) for limits.
  Invalid data or a box too small for the layout raises `ArgumentError`.

      iex> data = [{"Jan", 7}, {"Feb", 12}, {"Mar", 9}]
      iex> doc = Scribex.chart(Scribex.new(), 48, 48, :bar, data, width: 240, height: 140)
      iex> Scribex.remaining_height(doc) == Scribex.remaining_height(Scribex.new())
      true
  """
  @spec chart(
          t(),
          number(),
          number(),
          :bar | :line | :area | :pie | :donut,
          [{String.t(), number()}] | [{String.t(), [number()]}],
          keyword()
        ) :: t()
  def chart(doc, x, y, type, data, opts),
    do: Tagging.figure(doc, opts, &Scribex.Chart.draw(&1, x, y, type, data, &2))

  @doc group: "Text and tables"
  @doc """
  Flow a table from the current cursor. Columns are `{label, width}` pairs,
  optionally extended to `{label, width, alignment}`. Widths are points,
  `:auto` (sampled content) or `{:flex, weight}` shares of the remaining width.
  Cells wrap, headers repeat and rows stay together if they fit on a fresh
  page. Taller rows continue across pages. Accepts `:font`, `:size`, `:leading`,
  `:color`, `:align`, `:header_font`, `:header_fill` and `:padding`. Cells can
  contain the same styled spans as a paragraph. Set `:direction` and
  `:hyphenation` on the table or override them per cell. Column order stays
  fixed. See `paragraph/3` for supported hyphenation settings.
  Use `:style` on the table or its heading to select a theme style. Header
  and footer font defaults and white header text still apply. Padding can
  be a named theme gap. Use palette names anywhere a color is accepted.
  Use `:heading` (text, spans, or `{text, paragraph_style_options}`) to keep a
  section title on the page with the header and first row. If the first row is
  too tall, its first fragment stays with the heading. The heading options
  also accept `:id`, `:bookmark` and `:level`. Rows may be a stream.

  Tagged PDFs keep cells in row order, including across page breaks.
  Column labels become column headers. Repeated copies are decorative.
  The optional heading accepts `:tag` as in `paragraph/3` and defaults to `:h2`.

  Insert `{:group, label}` before a body row to start a full-width group.
  The label repeats below the column labels on continuation pages and
  columns until the next group. Use `:group_font` and `:group_fill` for
  defaults or pass `{text, options}` as the label to style a single group.
  Group labels do not count as body rows. Row spans cannot cross a group.

  Pass a `t:cell_style/0` callback as `:cell_style`. It receives the unwrapped
  value and one-based body row and column numbers once per supplied body cell,
  before measuring. Spans use their starting column. Return a keyword list
  with any of `:font`, `:color`, `:background`, `:padding`, `:align`, `:direction`,
  `:hyphenation` or `:valign`, or `[]` for no changes. Explicit cell options take precedence.

  Wrap a cell as `{value, options}` for `:font`, `:color`, `:background`, `:padding`, `:align`,
  `:valign` (top, middle, bottom), `:colspan` or `:rowspan`. Omit covered cells.
  Use `:striped` with a pair of colors, `:borders` (horizontal, vertical, all,
  or none), `:border_color` and `:border_width`. Pass `:footer` for one total
  or `:footer_rows` for multiple totals at the end. Use `:footer_fill` and
  `:footer_font` to style them.

      iex> doc = Scribex.new(size: :letter, margin: 36)
      iex> rows = Stream.map(1..3, fn n -> ["Order", n] end)
      iex> doc = Scribex.table(doc, [{"Item", :auto}, {"Units", {:flex, 1}, :right}], rows,
      ...>   size: 10, leading: 12, padding: 4)
      iex> Scribex.remaining_height(doc)
      640
  """
  @spec table(t(), [column(), ...], Enumerable.t(), keyword()) :: t()
  def table(doc, columns, rows, opts \\ []) when is_list(columns) do
    Scribex.Table.draw(doc, columns, rows, opts)
  end

  @doc group: "Text and tables"
  @doc """
  Build a table for a body cell of `table/4`. Its columns share the cell's
  inner width. It uses its own table options and the document theme.
  Inner column labels repeat when the cell continues on another page.
  Wrap the result in `{value, options}` for outer padding, alignment or spans.

  Supports one level of nesting. The inner rows are enumerated once per
  placement and buffered for measurement (up to 1,000 rows including totals).
  Use `table/4` directly for larger streams. Section headings and group
  headers belong to the outer table.

      iex> details = Scribex.nested_table([{"Part", {:flex, 1}}], [["Lens"], ["Cap"]])
      iex> rows = [{:group, "Photo"}, [details, -10]]
      iex> style = fn value, _, col -> if col == 2 and value < 0, do: [color: "#AA2200"], else: [] end
      iex> doc = Scribex.table(Scribex.new(), [{"Kit", 180}, {"Balance", 80}], rows, cell_style: style)
      iex> String.starts_with?(Scribex.render(doc), "%PDF")
      true
  """
  @spec nested_table([column(), ...], Enumerable.t(), keyword()) :: nested_table()
  def nested_table(columns, rows, opts \\ []) do
    unless is_list(columns) and columns != [] and Enumerable.impl_for(rows),
      do: raise(ArgumentError, "nested_table requires columns and an enumerable of rows")

    {:nested_table, columns, rows, Scribex.Table.Grid.options!(opts, true)}
  end

  @doc group: "Output"
  @doc "Build the complete PDF as iodata, suitable for IO.binwrite/2."
  @spec to_iodata(source()) :: iodata()
  def to_iodata(%__MODULE__{output: nil} = doc), do: Writer.document(doc)

  def to_iodata(%__MODULE__{}),
    do:
      raise(ArgumentError, "streaming documents are finalized by write_stream!/3 or stream_to/4")

  def to_iodata(text) when is_binary(text) do
    # Keep the original text API's 75 columns, 50 lines and baseline at 785 pt.
    new(margin: {50, 45.89}, compress: false)
    |> paragraph(text, font: :courier, size: 11, leading: 15, color: "#000000")
    |> to_iodata()
  end

  @doc group: "Output"
  @doc """
  Return the complete PDF as a binary. A plain string uses A4 pages in
  11-point Courier, with 75 columns and 50 lines per page.
  """
  @spec render(source()) :: binary()
  def render(source), do: source |> to_iodata() |> IO.iodata_to_binary()

  @doc group: "Output"
  @doc "Write a buffered PDF to a path, replacing an existing file. Raises `File.Error` on a filesystem error."
  @spec write!(Path.t(), source()) :: :ok
  def write!(path, source), do: File.write!(path, to_iodata(source))

  @doc group: "Output"
  @doc """
  Build a PDF directly to a file, flushing completed pages during layout.
  Accepts the same options as `new/1`. Build and return one document pipeline
  inside the callback, in the calling process. Once a page is flushed, continue
  from the returned document. The destination is replaced after successful completion.
  Tagged output retains structure references for each marked fragment until finalization.

      Scribex.write_stream!("orders.pdf", [page_numbers: true], fn doc ->
        rows = Stream.map(1..10_000, fn n -> [n, "Pending"] end)
        Scribex.table(doc, [{"Order", 90}, {"Status", {:flex, 1}}], rows)
      end)
  """
  @spec write_stream!(Path.t(), keyword(), (t() -> t())) :: :ok
  def write_stream!(path, opts \\ [], build) when is_function(build, 1),
    do: Writer.write_stream!(path, new(opts), build)

  @doc group: "Output"
  @doc """
  Send PDF iodata to a synchronous callback as the document is built.

  Accepts the same options as `new/1`. The callback receives the current state
  and a chunk of iodata, starting with the PDF header before `build` runs.
  Return `{:ok, updated_state}` to continue or `{:error, reason}` to stop.
  On failure the result includes the last successful state. Exceptions from
  either callback or finalization propagate.

  Both callbacks run in the calling process. Each write finishes before the
  writer continues. Return one document pipeline from `build` and always use
  the document returned after a page break. Chunk sizes vary. Shared resources,
  page totals and the cross-reference table are sent during finalization.

  Pass a chunked Plug connection and `&Plug.Conn.chunk/2` for a download.
  Bytes already sent cannot be recalled. Use `write_stream!/3` to preserve an
  existing file on failure.

      iex> count = fn n, data -> {:ok, n + IO.iodata_length(data)} end
      iex> {:ok, bytes} = Scribex.stream_to(0, count, fn doc ->
      ...>   doc |> Scribex.paragraph("One") |> Scribex.add_page() |> Scribex.paragraph("Two")
      ...> end)
      iex> bytes > 0
      true
  """
  @spec stream_to(
          state,
          (state, iodata() -> {:ok, state} | {:error, term()}),
          keyword(),
          (t() -> t())
        ) ::
          {:ok, state} | {:error, term(), state}
        when state: term()
  def stream_to(state, chunk, opts \\ [], build)
      when is_function(chunk, 2) and is_function(build, 1),
      do: Writer.stream_to(state, chunk, new(opts), build)
end
