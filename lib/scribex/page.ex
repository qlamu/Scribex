defmodule Scribex.Page do
  @moduledoc false
  alias Scribex.{Layout, Theme}

  # Layouts are stored in reverse page order. Keep the physical margins
  # separate from the drawing cursor, which can move between columns.
  def init(doc, opts) do
    regular =
      %{
        header: region!(opts[:header], :header),
        footer: region!(opts[:footer], :footer)
      }
      |> geometry(opts, doc.page_numbers, doc.theme)

    overrides = Keyword.validate!(opts[:first_page], [:header, :footer])

    first =
      Enum.reduce(overrides, regular, fn {key, value}, page ->
        Map.put(page, key, region!(value, key))
      end)

    validate_body!(first)
    start(%{doc | initial_layout: regular}, first)
  end

  def following(%{page_index: n, layouts: [layout | _]}) when n > 1, do: layout

  def following(doc) do
    current = hd(doc.layouts)
    %{current | header: doc.initial_layout.header, footer: doc.initial_layout.footer}
  end

  def next(doc, []), do: following(doc)

  def next(%{columns: columns}, _) when not is_nil(columns),
    do: raise(ArgumentError, "change page geometry outside columns")

  def next(doc, opts) do
    opts = Keyword.validate!(opts, [:size, :orientation, :margin])
    geometry(following(doc), opts, doc.page_numbers, doc.theme)
  end

  def start(doc, layout) do
    if doc.pdfa &&
         (layout.width < 3 or layout.height < 3 or layout.width > 14_400 or layout.height > 14_400),
       do: raise(ArgumentError, "PDF/A page dimensions must be between 3 and 14400 points")

    page = Map.merge(doc, layout)
    left = if doc.columns, do: doc.left, else: layout.left
    %{page | layouts: [layout | doc.layouts], left: left, cursor: Layout.body_top(page)}
  end

  defp page_size(layout, opts) do
    {w, h} =
      case Keyword.get_lazy(opts, :size, fn -> {layout.width, layout.height} end) do
        :a4 -> {595.28, 841.89}
        :letter -> {612, 792}
        :a4_landscape -> {841.89, 595.28}
        :letter_landscape -> {792, 612}
        {w, h} when is_number(w) and is_number(h) and w > 0 and h > 0 -> {w, h}
        _ -> raise ArgumentError, "invalid page size"
      end

    case Keyword.get(opts, :orientation, :as_given) do
      :as_given -> {w, h}
      :landscape -> {max(w, h), min(w, h)}
      :portrait -> {min(w, h), max(w, h)}
      _ -> raise ArgumentError, "orientation must be :portrait or :landscape"
    end
  end

  defp geometry(layout, opts, numbers, theme) do
    {w, h} = page_size(layout, opts)

    {mx, my} =
      case Keyword.get_lazy(opts, :margin, fn -> {layout.left, layout.top} end) do
        {x, y} -> {x, y}
        n -> {n, n}
      end

    mx = Theme.points(theme, mx)
    my = Theme.points(theme, my)

    unless is_number(mx) and is_number(my) and mx >= 0 and my >= 0 and w > 2 * mx and h > 2 * my,
      do: raise(ArgumentError, "margins must leave a positive content area")

    if numbers && my < max(20, numbers.size * 2),
      do:
        raise(
          ArgumentError,
          "page_numbers needs a vertical margin of at least 20 points and twice the font size"
        )

    page = Map.merge(layout, %{width: w, height: h, left: mx, top: my})
    validate_body!(page)
    page
  end

  defp validate_body!(page) do
    if Layout.capacity(page) <= 0,
      do: raise(ArgumentError, "header and footer must leave a positive body height")
  end

  defp region!(nil, _name), do: {0, nil}

  defp region!({height, draw}, _name)
       when is_number(height) and height > 0 and is_function(draw, 3),
       do: {height, draw}

  defp region!(_, name),
    do:
      raise(
        ArgumentError,
        "#{name} expects {height, draw} with a positive height and a 3-argument callback"
      )

  # A stream may already have been written when another page format appears.
  # Derive stable form names from geometry so revisiting a format reuses it.
  def region_name(layout, initial, key) do
    if elem(Map.fetch!(layout, key), 1) do
      type = if key == :header, do: "PageHeader", else: "PageFooter"

      cond do
        layout[key] != initial[key] -> "First" <> type
        dimensions(layout) == dimensions(initial) -> type
        true -> type <> "_" <> Enum.join(dimensions(layout), "_")
      end
    end
  end

  defp dimensions(page), do: [page.width, page.height, page.left, page.top]

  def numbers(false, _), do: false
  def numbers(true, theme), do: numbers([], theme)

  def numbers(opts, theme) when is_list(opts) do
    opts = Theme.options(theme, opts, [:font, :size, :color, :align, :fallback, :direction])

    opts =
      Keyword.validate!(opts,
        fallback: [],
        direction: :logical,
        format: "{page} / {total}",
        position: :bottom,
        align: :right,
        font: :helvetica,
        size: 9,
        color: "#526473"
      )

    Scribex.Bidi.direction!(opts[:direction])
    format = opts[:format]

    unless is_function(format, 2) or (is_binary(format) and String.valid?(format)),
      do: raise(ArgumentError, "page number format must be a string or a two-argument function")

    unless opts[:position] in [:top, :bottom] and opts[:align] in [:left, :center, :right],
      do: raise(ArgumentError, "invalid page number position or alignment")

    Layout.positive!(opts[:size], :size)
    Theme.ink(theme, opts[:color])
    Map.new(opts)
  end

  def numbers(_, _), do: raise(ArgumentError, "page_numbers must be a boolean or keyword list")

  def number(%{page_numbers: false}, _, used, _, _), do: {[], used}

  def number(doc, layout, used, index, total) do
    opts = doc.page_numbers

    text =
      case opts.format do
        fun when is_function(fun) ->
          fun.(index, total)

        template ->
          template
          |> String.replace("{page}", to_string(index))
          |> String.replace("{total}", to_string(total))
      end

    case text do
      nil ->
        {[], used}

      text when is_binary(text) ->
        style = Layout.style(doc, Map.to_list(opts))
        glyphs = Layout.single_line(text, style)

        center =
          if opts.position == :bottom, do: layout.height - layout.top / 2, else: layout.top / 2

        page = %{Map.merge(doc, layout) | used: used, ops: []}

        drawn =
          Layout.draw_text_line(
            page,
            glyphs,
            style,
            layout.left,
            center + style.size / 3,
            Layout.width(page)
          )

        {drawn.ops, drawn.used}

      _ ->
        raise ArgumentError, "page number formatter must return a string or nil"
    end
  end
end
