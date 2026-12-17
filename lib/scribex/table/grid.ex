defmodule Scribex.Table.Grid do
  @moduledoc false
  alias Scribex.{Bidi, Debug, Layout, TextLayout, Theme}

  def columns([], _), do: raise(ArgumentError, "table needs at least one column")

  def columns(specs, default_align) do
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
    rows
    |> Stream.with_index(1)
    |> Stream.chunk_while(
      {[], %{}},
      fn {values, index}, {pending, occupied} ->
        fill = elem(table.stripes, rem(index - 1, 2))
        {cells, occupied} = row(values, index, occupied, table, table.body, fill)

        case map_size(occupied) do
          0 -> {:cont, Enum.reverse([cells | pending]), {[], %{}}}
          _ -> {:cont, {[cells | pending], occupied}}
        end
      end,
      fn
        {[], _} = state -> {:cont, state}
        _ -> raise ArgumentError, "rowspan extends beyond the last table row"
      end
    )
  end

  def single_row(values, table, style, fill) do
    {cells, occupied} = row(values, 1, %{}, table, style, fill)
    if map_size(occupied) > 0, do: raise(ArgumentError, "rowspan requires body rows")
    cells
  end

  defp row(values, index, occupied, table, style, fill) when is_list(values) do
    columns = table.columns
    count = tuple_size(columns)

    {cells, {_, occupied}} =
      Enum.map_reduce(values, {0, occupied}, fn value, {next, taken} ->
        start = Enum.find(next..count, &(not Map.has_key?(taken, &1)))
        if start == count, do: wrong_count!(index)
        column = elem(columns, start)
        cell = cell(value, table, column.align, style, fill)
        stop = start + cell.colspan - 1

        if stop >= count or Enum.any?(start..stop, &Map.has_key?(taken, &1)),
          do: wrong_count!(index)

        last = index + cell.rowspan - 1
        taken = Enum.reduce(start..stop, taken, &Map.put(&2, &1, last))
        {Map.put(cell, :column, start), {stop + 1, taken}}
      end)

    if map_size(occupied) != count, do: wrong_count!(index)
    {cells, Map.reject(occupied, fn {_, last} -> last == index end)}
  end

  defp row(_, index, _, _, _, _), do: wrong_count!(index)
  defp wrong_count!(index), do: raise(ArgumentError, "wrong cell count in row #{index}")

  defp cell(value, table, align, style, fill) do
    {value, opts} =
      case value do
        {text, opts} when is_list(opts) ->
          {text,
           Keyword.validate!(opts, [
             :padding,
             :background,
             :align,
             :direction,
             :valign,
             :colspan,
             :rowspan
           ])}

        _ ->
          {value, []}
      end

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

    # Preserve String.Chars for ordinary cells, including nested chardata.
    text = if is_list(value) and Enum.any?(value, &is_tuple/1), do: value, else: to_string(value)

    %{
      text: text,
      style: %{
        style
        | align: alignment!(Keyword.get(opts, :align, align)),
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
      measurements =
        for row <- [table.labels | table.footer ++ sample],
            cell <- row,
            cell.colspan == 1,
            not is_number(elem(table.columns, cell.column).width),
            reduce: %{} do
          acc ->
            lines = Layout.fixed_lines(cell.text, available, %{cell.style | align: :left}, doc)
            {minimum, preferred} = Map.get(acc, cell.column, {0, 0})
            widths = for line <- lines, unit <- line, do: TextLayout.minimum(unit)
            widest = Enum.max(widths, fn -> 0 end)
            minimum = max(minimum, max(1, widest * cell.style.size / 1000) + 2 * cell.padding)
            natural = Enum.max(Enum.map(lines, &Layout.advance(&1, cell.style.size)))

            Map.put(
              acc,
              cell.column,
              {minimum, max(minimum, max(preferred, natural + 2 * cell.padding))}
            )
        end

      distribute(doc, specs, measurements, available - fixed)
    end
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
