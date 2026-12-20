defmodule Scribex.Table.Grid do
  @moduledoc false
  alias Scribex.{Bidi, Debug, Font, Layout, TextLayout, Theme}

  @styles [:font, :color, :padding, :background, :align, :direction, :hyphenation, :valign]

  @nested_limit 1_000
  @table_options [
    :cell_style,
    :header_font,
    :header_fill,
    :padding,
    :striped,
    :borders,
    :border_color,
    :border_width,
    :footer,
    :footer_rows,
    :footer_fill,
    :footer_font,
    :style | Theme.keys()
  ]

  def options!(opts, nested) do
    keys =
      if nested, do: @table_options, else: [:heading, :group_font, :group_fill | @table_options]

    Keyword.validate!(opts, keys)
  end

  def new(doc, specs, opts, nested) do
    opts = options!(opts, nested)
    opts = Theme.options(doc.theme, opts)
    columns = columns(specs, Keyword.get(opts, :align, :left))
    body = Layout.style(doc, opts)
    bold = if is_map(body.font), do: body.key, else: :helvetica_bold

    header =
      Layout.style(
        doc,
        Keyword.merge(opts, font: Keyword.get(opts, :header_font, bold), color: "#FFFFFF")
      )

    borders = Keyword.get(opts, :borders, :horizontal)

    unless borders in [:none, :horizontal, :vertical, :all],
      do: raise(ArgumentError, "invalid table borders")

    if Keyword.has_key?(opts, :cell_style) and not is_function(opts[:cell_style], 3),
      do: raise(ArgumentError, "cell_style must be a function of value, row and column")

    table = %{
      nested: nested,
      auto: Enum.any?(columns, &(&1.width == :auto)),
      cell_style: opts[:cell_style],
      group_style:
        Layout.style(doc, Keyword.put(opts, :font, Keyword.get(opts, :group_font, bold))),
      group_fill: Theme.ink(doc.theme, Keyword.get(opts, :group_fill, "#E9EEF2")),
      fonts: doc.fonts,
      theme: doc.theme,
      columns: List.to_tuple(columns),
      body: body,
      padding:
        Layout.positive!(Theme.points(doc.theme, Keyword.get(opts, :padding, 5)), :padding),
      borders: borders,
      border_color:
        if(Keyword.has_key?(opts, :border_color),
          do: Theme.ink(doc.theme, opts[:border_color]),
          else: "0.78 0.81 0.83"
        ),
      border_width: Layout.positive!(Keyword.get(opts, :border_width, 0.5), :border_width),
      stripes: stripes(doc.theme, opts[:striped])
    }

    labels =
      single_row(
        Enum.map(columns, & &1.label),
        table,
        header,
        Theme.ink(doc.theme, Keyword.get(opts, :header_fill, "#233C50"))
      )

    footer = footer(doc, table, opts, bold)
    Map.merge(table, %{labels: labels, footer: footer, heading: opts[:heading]})
  end

  defp stripes(_, nil), do: {nil, nil}
  defp stripes(theme, {odd, even}), do: {Theme.ink(theme, odd), Theme.ink(theme, even)}
  defp stripes(_, _), do: raise(ArgumentError, "striped expects a pair of colors")

  defp footer(doc, table, opts, bold) do
    if Keyword.has_key?(opts, :footer) and Keyword.has_key?(opts, :footer_rows),
      do: raise(ArgumentError, "choose either :footer or :footer_rows")

    rows = if opts[:footer], do: [opts[:footer]], else: Keyword.get(opts, :footer_rows, [])
    unless is_list(rows), do: raise(ArgumentError, "footer_rows must be a list of rows")
    if table.nested and length(rows) > @nested_limit, do: too_many_rows!()
    style = Layout.style(doc, Keyword.put(opts, :font, Keyword.get(opts, :footer_font, bold)))
    fill = Theme.ink(doc.theme, Keyword.get(opts, :footer_fill, "#E9EEF2"))
    Enum.map(rows, &single_row(&1, table, style, fill))
  end

  defp columns([], _), do: raise(ArgumentError, "table needs at least one column")

  defp columns(specs, default_align) do
    Enum.map(specs, fn
      {label, width} -> column(label, width, default_align)
      {label, width, align} -> column(label, width, align)
      spec -> raise ArgumentError, "invalid column #{inspect(spec)}"
    end)
  end

  defp column(label, width, align) do
    case width do
      :auto -> :ok
      {:flex, weight} -> Layout.positive!(weight, :weight)
      points when is_number(points) and points > 0 -> :ok
      _ -> raise ArgumentError, "invalid column widths, expected points, :auto or {:flex, weight}"
    end

    %{label: label, width: width, align: alignment!(align)}
  end

  defp alignment!(align) when align in [:left, :center, :right, :justify], do: align
  defp alignment!(_), do: raise(ArgumentError, "invalid cell alignment")

  # Only rows joined by a vertical span need to be laid out together.
  # Each occupied column records the last row that uses it.
  def groups(rows, table) do
    Stream.chunk_while(
      rows,
      {1, [], %{}, nil},
      fn
        {:group, _}, _ when table.nested ->
          raise ArgumentError, "group headers require an outer table"

        {:group, _}, {_, [_ | _], _, _} ->
          raise ArgumentError, "rowspan cannot cross a group header"

        {:group, label}, {index, [], occupied, nil} ->
          {:cont, {index, [], occupied, group_header(label, table)}}

        {:group, _}, _ ->
          raise ArgumentError, "group header must be followed by a body row"

        values, {index, pending, occupied, header} ->
          fill = elem(table.stripes, rem(index - 1, 2))
          {cells, occupied} = row(values, index, occupied, table, table.body, fill)

          case map_size(occupied) do
            0 -> {:cont, {header, Enum.reverse([cells | pending])}, {index + 1, [], %{}, nil}}
            _ -> {:cont, {index + 1, [cells | pending], occupied, header}}
          end
      end,
      fn
        {_, [], _, nil} = state -> {:cont, state}
        {_, [], _, _} -> raise ArgumentError, "group header must be followed by a body row"
        _ -> raise ArgumentError, "rowspan extends beyond the last table row"
      end
    )
  end

  defp group_header(label, table) do
    {text, opts} =
      case label do
        {text, opts} when is_list(opts) -> {text, Keyword.validate!(opts, @styles)}
        text -> {text, []}
      end

    opts = Keyword.merge([align: :left, colspan: tuple_size(table.columns)], opts)
    single_row([{text, opts}], table, table.group_style, table.group_fill)
  end

  defp single_row(values, table, style, fill) do
    {cells, occupied} = row(values, nil, %{}, table, style, fill)
    if map_size(occupied) > 0, do: raise(ArgumentError, "rowspan requires body rows")
    cells
  end

  defp row(values, index, occupied, table, style, fill) when is_list(values) do
    columns = table.columns
    count = tuple_size(columns)

    row_number = index || 1

    {cells, {_, occupied}} =
      Enum.map_reduce(values, {0, occupied}, fn value, {next, taken} ->
        start = Enum.find(next..count, &(not Map.has_key?(taken, &1)))
        if start == count, do: wrong_count!(index)
        column = elem(columns, start)
        cell = cell(value, table, column.align, style, fill, index, start)
        stop = start + cell.colspan - 1

        if stop >= count or Enum.any?(start..stop, &Map.has_key?(taken, &1)),
          do: wrong_count!(index)

        last = row_number + cell.rowspan - 1
        taken = Enum.reduce(start..stop, taken, &Map.put(&2, &1, last))
        {Map.put(cell, :column, start), {stop + 1, taken}}
      end)

    if map_size(occupied) != count, do: wrong_count!(index)
    {cells, Map.reject(occupied, fn {_, last} -> last == row_number end)}
  end

  defp row(_, index, _, _, _, _), do: wrong_count!(index)
  defp wrong_count!(nil), do: wrong_count!(1)
  defp wrong_count!(index), do: raise(ArgumentError, "wrong cell count in row #{index}")

  defp cell(value, table, align, style, fill, index, start) do
    {value, opts} =
      case value do
        {text, opts} when is_list(opts) ->
          {text, Keyword.validate!(opts, [:colspan, :rowspan | @styles])}

        _ ->
          {value, []}
      end

    opts =
      if index && table.cell_style do
        defaults = table.cell_style.(value, index, start + 1)

        unless Keyword.keyword?(defaults),
          do: raise(ArgumentError, "cell_style must return a keyword list")

        Keyword.merge(Keyword.validate!(defaults, @styles), opts)
      else
        opts
      end

    build_cell(content(value, table, index), opts, table, align, style, fill)
  end

  # Plain cells share the resolved table style without revalidating its defaults.
  defp build_cell(content, [], table, align, style, fill) do
    %{
      content: content,
      style: %{style | align: align},
      padding: table.padding,
      fill: fill,
      valign: :top,
      colspan: 1,
      rowspan: 1
    }
  end

  defp build_cell(content, opts, table, align, style, fill) do
    style =
      case Keyword.fetch(opts, :font) do
        {:ok, key} -> %{style | key: key, font: Font.lookup!(table, key)}
        :error -> style
      end

    style =
      if Keyword.has_key?(opts, :color),
        do: %{style | color: Theme.ink(table.theme, opts[:color])},
        else: style

    padding =
      case Keyword.fetch(opts, :padding) do
        :error -> table.padding
        {:ok, value} -> Theme.points(table.theme, value)
      end

    unless is_number(padding) and padding >= 0,
      do: raise(ArgumentError, "cell padding must be nonnegative")

    valign = Keyword.get(opts, :valign, :top)

    unless valign in [:top, :middle, :bottom],
      do: raise(ArgumentError, "invalid vertical alignment")

    %{
      content: content,
      style: %{
        style
        | align: alignment!(Keyword.get(opts, :align, align)),
          hyphenation:
            Scribex.Hyphenation.language!(Keyword.get(opts, :hyphenation, style.hyphenation)),
          direction: Bidi.direction!(Keyword.get(opts, :direction, style.direction))
      },
      padding: padding,
      fill:
        if(Keyword.has_key?(opts, :background),
          do: Theme.ink(table.theme, opts[:background]),
          else: fill
        ),
      valign: valign,
      colspan: span!(opts, :colspan),
      rowspan: span!(opts, :rowspan)
    }
  end

  defp content({:nested_table, _, _, _}, table, index) when is_nil(index) or table.nested,
    do: raise(ArgumentError, "nested tables require an outer body cell")

  defp content({:nested_table, columns, rows, opts}, table, _) do
    inner = new(table, columns, opts, true)
    limit = @nested_limit - length(inner.footer)

    body =
      rows
      |> Stream.with_index()
      |> Stream.map(fn
        {row, i} when i < limit -> row
        _ -> too_many_rows!()
      end)
      |> groups(inner)
      |> Enum.flat_map(&elem(&1, 1))

    Map.put(inner, :rows, body)
  end

  # Preserve String.Chars for ordinary cells, including nested chardata.
  defp content(value, _, _) do
    if is_list(value) and Enum.any?(value, &is_tuple/1), do: value, else: to_string(value)
  end

  defp too_many_rows!,
    do: raise(ArgumentError, "nested tables support at most 1000 rows including totals")

  defp span!(opts, key) do
    n = Keyword.get(opts, key, 1)
    unless is_integer(n) and n > 0, do: raise(ArgumentError, "#{key} must be a positive integer")
    n
  end

  @width_error "column widths must fit the page and leave room for text"

  # A single bounded sample works for one-shot streams as well as lists.
  # Wide spanning cells wrap to their combined width after sizing.
  def widths(doc, table, sample) do
    specs = Enum.map(Tuple.to_list(table.columns), & &1.width)
    available = Layout.width(doc)
    fixed = Enum.sum(for w <- specs, is_number(w), do: w)
    if fixed > available + 1.0e-8, do: Debug.exceeds!(doc, @width_error, :width, fixed, available)

    if Enum.all?(specs, &is_number/1) do
      specs
    else
      distribute(doc, specs, measurements(doc, table, sample, available), available - fixed)
    end
  end

  defp measurements(doc, table, sample, available) do
    for row <- [table.labels | table.footer ++ sample],
        cell <- row,
        cell.colspan == 1,
        not is_number(elem(table.columns, cell.column).width),
        reduce: %{} do
      acc ->
        {min_width, natural} = measure(doc, cell, available)
        {minimum, preferred} = Map.get(acc, cell.column, {0, 0})
        minimum = max(minimum, min_width + 2 * cell.padding)

        Map.put(
          acc,
          cell.column,
          {minimum, max(minimum, max(preferred, natural + 2 * cell.padding))}
        )
    end
  end

  defp measure(doc, %{content: %{nested: true} = inner}, available) do
    sizes = measurements(doc, inner, inner.rows, available)

    inner.columns
    |> Tuple.to_list()
    |> Enum.with_index()
    |> Enum.reduce({0, 0}, fn {col, i}, {min, preferred} ->
      {a, b} = Map.get(sizes, i, {col.width, col.width})
      {min + a, preferred + b}
    end)
  end

  defp measure(doc, cell, available) do
    lines = Layout.fixed_lines(cell.content, available, %{cell.style | align: :left}, doc)
    widths = for line <- lines, unit <- line, do: TextLayout.minimum(unit)
    widest = Enum.max(widths, fn -> 0 end)

    {max(1, widest * cell.style.size / 1000),
     Enum.max(Enum.map(lines, &Layout.advance(&1, cell.style.size)))}
  end

  defp distribute(doc, specs, measurements, space) do
    indexed = Enum.with_index(specs)
    minimum = Enum.sum(for {_, {min, _}} <- measurements, do: min)
    if minimum > space + 1.0e-8, do: Debug.exceeds!(doc, @width_error, :width, minimum, space)

    extra =
      for {:auto, i} <- indexed do
        {min, preferred} = Map.fetch!(measurements, i)
        preferred - min
      end
      |> Enum.sum()

    factor = if extra > 0, do: min(1, max(0, space - minimum) / extra), else: 0

    auto =
      for {:auto, i} <- indexed, into: %{} do
        {min, preferred} = Map.fetch!(measurements, i)
        {i, min + (preferred - min) * factor}
      end

    weights = for {{:flex, weight}, i} <- indexed, do: {i, weight}
    flex = shares(weights, space - Enum.sum(Map.values(auto)), measurements)

    Enum.map(indexed, fn
      {:auto, i} -> Map.fetch!(auto, i)
      {{:flex, _}, i} -> Map.fetch!(flex, i)
      {width, _} -> width
    end)
  end

  defp shares([], _, _), do: %{}

  defp shares(weights, space, measurements) do
    unit = space / Enum.sum(for {_, weight} <- weights, do: weight)

    {small, rest} =
      Enum.split_with(weights, fn {i, weight} ->
        weight * unit < elem(Map.fetch!(measurements, i), 0)
      end)

    if small == [] do
      Map.new(weights, fn {i, weight} -> {i, weight * unit} end)
    else
      fixed = Map.new(small, fn {i, _} -> {i, elem(Map.fetch!(measurements, i), 0)} end)
      Map.merge(fixed, shares(rest, space - Enum.sum(Map.values(fixed)), measurements))
    end
  end

  def invalid_widths!,
    do: raise(ArgumentError, @width_error)
end
