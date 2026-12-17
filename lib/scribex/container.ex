defmodule Scribex.Container do
  @moduledoc false
  alias Scribex.{Columns, Debug, Layout, Page, Theme}

  def draw(doc, opts, build) do
    options!(opts)
    unless is_function(build, 1), do: raise(ArgumentError, "expected a container callback")
    run(doc, frame(doc, opts), 0, build)
  end

  def row(doc, builders, opts) do
    options!(opts)
    builders!(builders)

    {weights, opts} =
      Keyword.pop_lazy(opts, :widths, fn -> List.duplicate(1, length(builders)) end)

    {frame, gap, valign} = row_options(doc, opts)

    run(doc, frame, 0, fn canvas ->
      Columns.independent(canvas, weights, builders, gap, valign)
    end)
  end

  def grid(doc, count, builders, opts) do
    unless is_integer(count) and count > 0,
      do: raise(ArgumentError, "grid columns must be a positive integer")

    options!(opts)
    builders!(builders)
    {row_gap, opts} = Keyword.pop(opts, :row_gap, Keyword.get(opts, :gap, 8))
    row_gap = length!(doc, row_gap, :row_gap)
    {frame, gap, valign} = row_options(doc, opts)
    width = (frame.inner - (count - 1) * gap) / count
    Layout.positive!(width, "grid cell width")

    # Keep the last row's tracks at their normal width without allocating
    # callbacks for missing cells.
    builders
    |> Stream.chunk_every(count)
    |> Stream.with_index()
    |> Enum.reduce(doc, fn {cells, index}, page ->
      run(page, frame, if(index == 0, do: 0, else: row_gap), fn canvas ->
        Columns.independent(canvas, List.duplicate(1, length(cells)), cells, gap, valign, width)
      end)
    end)
  end

  defp options!(opts) do
    unless Keyword.keyword?(opts) and length(opts) == map_size(Map.new(opts)),
      do: raise(ArgumentError, "layout options must be a keyword list with unique keys")
  end

  defp builders!(builders) do
    unless is_list(builders) and builders != [] and Enum.all?(builders, &is_function(&1, 1)),
      do: raise(ArgumentError, "expected a nonempty list of one-argument layout callbacks")
  end

  defp row_options(doc, opts) do
    {gap, opts} = Keyword.pop(opts, :gap, 8)
    {valign, opts} = Keyword.pop(opts, :valign, :top)

    unless valign in [:top, :middle, :bottom],
      do: raise(ArgumentError, "invalid vertical alignment")

    {frame(doc, opts), length!(doc, gap, :gap), valign}
  end

  defp frame(%{group: {:positioned, _, _}}, _),
    do: raise(ArgumentError, "containers require flow layout")

  defp frame(doc, opts) do
    opts =
      Keyword.validate!(opts, [
        :background,
        :border,
        :border_width,
        width: Layout.width(doc),
        padding: 0,
        radius: 0,
        align: :left
      ])

    width = Layout.positive!(opts[:width], :width)
    extra = Layout.width(doc) - width

    if extra < 0,
      do:
        Debug.exceeds!(
          doc,
          "container exceeds the available width",
          :width,
          width,
          Layout.width(doc)
        )

    offset =
      case opts[:align] do
        :left -> 0
        :center -> extra / 2
        :right -> extra
        _ -> raise ArgumentError, "invalid container alignment"
      end

    {px, py} =
      case opts[:padding] do
        {x, y} -> {x, y}
        n -> {n, n}
      end

    background = ink(doc, opts, :background)
    border = ink(doc, opts, :border)

    if is_nil(border) and Keyword.has_key?(opts, :border_width),
      do: raise(ArgumentError, "border_width requires a border color")

    stroke =
      if border, do: Layout.positive!(Keyword.get(opts, :border_width, 1), :border_width), else: 0

    x = length!(doc, px, :padding) + stroke
    y = length!(doc, py, :padding) + stroke
    inner = Layout.positive!(width - 2 * x, "container inner width")

    %{
      width: width,
      inner: inner,
      offset: offset,
      x: x,
      y: y,
      fill: background,
      border: border,
      stroke: stroke,
      radius: length!(doc, opts[:radius], :radius)
    }
  end

  defp ink(doc, opts, key) do
    if Keyword.has_key?(opts, key), do: Theme.ink(doc.theme, opts[key])
  end

  defp length!(doc, value, key) do
    n = Theme.points(doc.theme, value)
    unless is_number(n) and n >= 0, do: raise(ArgumentError, "#{key} must be nonnegative")
    n
  end

  defp run(doc, frame, gap, build) do
    token = make_ref()
    scope = %{token: token, width: frame.inner, container: frame, gap: gap, parent: doc}

    case build.(canvas(scope)) do
      %Scribex{columns: %{token: ^token}} = drawn -> finish(drawn, false)
      _ -> raise ArgumentError, "container callback must return the supplied document pipeline"
    end
  end

  # Measure against a fresh body, or the remaining first page if it offers
  # more room. Only the current fragment is detached from the parent writer.
  defp canvas(%{parent: doc, container: frame} = scope) do
    regular = Page.following(doc)

    layout =
      if Layout.remaining(doc) - scope.gap > Layout.capacity(regular) do
        %{regular | header: {doc.cursor + scope.gap - doc.top, nil}, footer: doc.footer}
      else
        regular
      end

    layout = %{layout | top: layout.top + frame.y}

    if Layout.capacity(layout) <= 0,
      do: raise(ArgumentError, "container padding and border must leave room for content")

    %{
      Map.merge(doc, layout)
      | left: doc.left + frame.offset + frame.x,
        cursor: Layout.body_top(layout),
        columns: scope,
        layouts: [layout],
        output: nil,
        finished: [],
        ops: [],
        links: [],
        marks: []
    }
  end

  # A break proves that this fragment needs a full body. Commit it before
  # continuing so a streamed table never requires replay or a page buffer.
  def next(doc) do
    page = doc |> finish(true) |> Layout.new_page()
    canvas(%{doc.columns | parent: page, gap: 0})
  end

  defp finish(doc, split?) do
    %{parent: parent, container: frame, gap: gap} = doc.columns
    top = Layout.body_top(doc)
    height = if(split?, do: Layout.capacity(doc), else: doc.cursor - top) + 2 * frame.y

    page =
      if Layout.remaining(parent) + 1.0e-8 >= height + gap do
        parent = Debug.space(parent, gap)
        %{parent | cursor: parent.cursor + gap}
      else
        Columns.advance(parent, height)
      end

    page = Layout.ensure_room(page, height)
    left = page.left + frame.offset
    dx = left + frame.x - doc.left
    dy = top - page.cursor - frame.y
    placed = page |> paint(frame, left, height) |> Layout.place(doc, dx, dy, height)

    if page.debug and height > 0,
      do: Debug.box(placed, :region, left, page.cursor, frame.width, height),
      else: placed
  end

  defp paint(page, %{fill: nil, border: nil}, _, _), do: page
  defp paint(page, _, _, height) when height == 0, do: page

  defp paint(page, frame, left, height) do
    x = left + frame.stroke / 2
    y = page.cursor + frame.stroke / 2
    w = frame.width - frame.stroke
    h = height - frame.stroke
    radius = min(frame.radius, min(w, h) / 2)

    path =
      if radius > 0,
        do: Layout.rounded_rect_path(page, x, y, w, h, radius),
        else: Layout.rect_path(page, x, y, w, h)

    Layout.paint(page, path, frame.fill, frame.border, frame.stroke, nil)
  end
end
