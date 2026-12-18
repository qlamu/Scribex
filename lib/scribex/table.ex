defmodule Scribex.Table do
  @moduledoc false
  alias Scribex.{Columns, Debug, Layout, Navigation, Page, Tagging, Theme}
  alias Scribex.Table.Grid

  @epsilon 1.0e-8
  @sample_size 50

  def draw(doc, specs, rows, opts) do
    table = Grid.new(doc, specs, opts, false)
    sample_size = if table.auto, do: @sample_size, else: 1

    {page, state} =
      rows
      |> Grid.groups(table)
      |> with_footer(table.footer)
      |> Stream.chunk_every(sample_size)
      |> Enum.reduce({doc, nil}, fn batch, {page, state} ->
        state = state || prepare(page, table, Enum.flat_map(batch, &elem(&1, 1)))

        Enum.reduce(batch, {page, state}, fn {label, group}, {page, state} ->
          state = begin_group(page, label, state)
          rows = wrap(page, Tagging.rows(group, state.structure, false), state.edges)
          {place(page, rows, state), %{state | started: true, new_group: false}}
        end)
      end)

    if state, do: page, else: place(page, [], prepare(page, table, []))
  end

  # Hold one group back so a total stays with the final row whenever possible.
  defp with_footer(groups, []), do: groups

  defp with_footer(groups, footer) do
    Stream.chunk_while(
      groups,
      [],
      fn
        group, [] -> {:cont, group}
        group, previous -> {:cont, previous, group}
      end,
      fn
        [] -> {:cont, {nil, footer}, []}
        {label, last} -> {:cont, {label, last ++ footer}, []}
      end
    )
  end

  defp prepare(doc, table, sample, parent \\ []) do
    widths = Grid.widths(doc, table, sample)
    edges = [0 | Enum.scan(widths, &+/2)] |> List.to_tuple()
    width = Enum.sum(widths)
    heading = heading(doc, table.heading, width)
    structure = Tagging.table(doc, parent)
    header = wrap(doc, [table.labels], edges) |> Tagging.rows(structure, true)
    header_height = hd(heights(header))

    Layout.check_height!(doc, header_height, "table header is taller than the page")

    Map.merge(table, %{
      edges: edges,
      width: width,
      started: false,
      new_group: false,
      group: [],
      group_height: 0,
      header: header,
      header_height: header_height,
      heading: heading,
      structure: structure
    })
  end

  defp begin_group(_, nil, table), do: table

  defp begin_group(doc, label, table) do
    group = wrap(doc, [label], table.edges) |> Tagging.rows(table.structure, :group)
    %{table | group: group, group_height: hd(heights(group)), new_group: true}
  end

  defp heading(_, nil, _), do: %{height: 0, lines: [], entry: nil}

  defp heading(doc, {text, opts}, width)
       when (is_binary(text) or is_list(text)) and is_list(opts) do
    opts =
      Keyword.validate!(opts, [
        :style,
        :tag,
        :id,
        :bookmark,
        :level | Theme.keys()
      ])

    path = Tagging.text(doc, Tagging.role!(opts, :h2))
    opts = Theme.options(doc.theme, opts)

    style =
      Layout.style(doc, Keyword.put_new(opts, :font, :helvetica_bold))
      |> Map.put(:structure, path)

    lines = Layout.fixed_lines(text, width, style, doc)

    %{
      height: length(lines) * style.leading,
      lines: lines,
      style: style,
      entry: Navigation.entry(text, opts)
    }
  end

  defp heading(doc, text, width) when is_binary(text) or is_list(text),
    do: heading(doc, {text, []}, width)

  defp heading(_, _, _), do: raise(ArgumentError, "expected heading text or {text, options}")

  defp wrap(doc, rows, edges) do
    Enum.map(rows, fn row ->
      Enum.map(row, fn cell ->
        x = elem(edges, cell.column)
        width = elem(edges, cell.column + cell.colspan) - x
        box = width - 2 * cell.padding
        if box <= 0, do: Grid.invalid_widths!()
        box_cell = cell |> Map.delete(:content) |> Map.merge(%{x: x, width: width})
        wrap_content(doc, box_cell, cell.content, box)
      end)
    end)
  end

  defp wrap_content(doc, cell, %{nested: true} = inner, box) do
    # Size against the cell's content area. Keep page/column flow in the
    # outer table, including when a page boundary splits both grids.
    local = %{doc | columns: %{width: box}}
    table = prepare(local, inner, inner.rows, Map.get(cell.style, :structure, []))
    rows = Tagging.rows(inner.rows ++ inner.footer, table.structure, false)
    rows = wrap(local, rows, table.edges)

    table =
      Map.take(table, [:header, :header_height, :width, :borders, :border_color, :border_width])

    Map.put(cell, :inner, inner_fragment(table, rows, heights(rows), false))
  end

  defp wrap_content(doc, cell, text, box) do
    lines = Layout.fixed_lines(text, box, cell.style, doc)
    Map.merge(cell, %{lines: lines, count: length(lines)})
  end

  defp inner_fragment(table, rows, sizes, repeat?) do
    %{
      table: table,
      rows: rows,
      heights: sizes,
      repeat: repeat?,
      height: table.header_height + Enum.sum(sizes)
    }
  end

  defp content_height(%{inner: inner}), do: inner.height
  defp content_height(cell), do: cell.count * cell.style.leading

  defp first_height(%{inner: inner}) do
    inner.table.header_height +
      case inner.rows do
        [] -> 0
        [row | _] -> first_row_height(row)
      end
  end

  defp first_height(cell), do: min(cell.count, 1) * cell.style.leading

  defp first_row_height(row),
    do: Enum.max(for cell <- row, do: first_height(cell) + 2 * cell.padding)

  # A spanning cell constrains the bottom of its final row. Earlier rows can
  # retain their natural heights, including those under overlapping spans.
  defp heights(rows) do
    {heights, _} =
      Enum.map_reduce(rows, {0, 0, %{}}, fn cells, {index, top, bottoms} ->
        {minimum, bottoms} =
          Enum.reduce(cells, {top, bottoms}, fn cell, {minimum, acc} ->
            last = index + cell.rowspan - 1
            bottom = top + content_height(cell) + 2 * cell.padding
            # A page may end after this row. Leave room for the first line
            # even if all the other cells have less padding.
            first = top + first_height(cell) + 2 * cell.padding
            {max(minimum, first), Map.update(acc, last, bottom, &max(&1, bottom))}
          end)

        {bottom, bottoms} = Map.pop(bottoms, index, top)
        bottom = max(minimum, bottom)
        {bottom - top, {index + 1, bottom, bottoms}}
      end)

    heights
  end

  defp place(doc, rows, table) do
    heights = heights(rows)
    heading_height = if table.started, do: 0, else: table.heading.height
    # A first-page region can leave more or less space than the standard body.
    # Keep a group intact if it can fit here or on the next fresh page.
    capacity = max(Layout.remaining(doc), Layout.capacity(Page.following(doc)))
    room = capacity - heading_height - header_height(table)
    needed = required_height(doc, rows, Enum.sum(heights), room)

    group_height = if table.new_group, do: table.group_height, else: 0

    page =
      cond do
        not table.started ->
          start(doc, table, max(0, needed))

        needed + group_height > Layout.remaining(doc) + @epsilon ->
          draw_header(Columns.advance(doc, header_height(table) + needed), table)

        table.new_group ->
          draw_group(doc, table, false)

        true ->
          doc
      end

    fragments(page, table, rows, heights)
  end

  # A row too tall for even a fresh page can start below a full-width
  # introduction. Its continuation can use the other columns on that page.
  defp required_height(%{columns: %{step: _}}, [row | _], height, room)
       when height > room + @epsilon do
    first_row_height(row)
  end

  defp required_height(_, _, height, room), do: min(height, room)

  defp start(doc, table, height) do
    needed = table.heading.height + header_height(table) + height

    Layout.check_height!(doc, needed, "table heading and header must fit on one page")

    page = doc |> Layout.ensure_room(needed) |> Navigation.place(table.heading.entry)

    page =
      Enum.reduce(table.heading.lines, page, fn line, page ->
        Layout.draw_flow_line(page, line, table.heading.style, table.width)
      end)

    draw_header(page, table, false)
  end

  defp header_height(table), do: table.header_height + table.group_height

  defp draw_header(doc, table, repeat? \\ true) do
    if header_height(table) > Layout.remaining(doc) + @epsilon,
      do:
        Debug.exceeds!(
          doc,
          "table header is taller than the page",
          :height,
          header_height(table),
          Layout.remaining(doc)
        )

    doc
    |> draw_band(table, table.header, table.header_height, repeat?)
    |> draw_group(table, repeat? and not table.new_group)
  end

  defp draw_group(doc, %{group: []}, _), do: doc

  defp draw_group(doc, table, repeat?),
    do: draw_band(doc, table, table.group, table.group_height, repeat?)

  defp draw_band(doc, table, rows, height, repeat?) do
    if repeat? and doc.tagged do
      Tagging.mark(doc, nil, &draw_rows(&1, table, rows, [height], true))
    else
      draw_rows(doc, table, rows, [height], true)
    end
  end

  defp fragments(doc, table, rows, heights) do
    available = Layout.remaining(doc)

    if Enum.sum(heights) <= available + @epsilon do
      draw_rows(doc, table, rows, heights)
    else
      {head, sizes, tail} = split(rows, heights, available)
      tail_heights = heights(tail)
      capacity = Layout.capacity(Page.following(doc))
      room = capacity - header_height(table)
      needed = header_height(table) + required_height(doc, tail, hd(tail_heights), room)

      page =
        doc
        |> draw_rows(table, head, sizes)
        |> Columns.advance(min(needed, capacity))
        |> draw_header(%{table | new_group: false})

      fragments(page, table, tail, tail_heights)
    end
  end

  defp split(rows, heights, available) do
    count =
      heights |> Enum.scan(&+/2) |> Enum.take_while(&(&1 <= available + @epsilon)) |> length()

    if count == 0 do
      [row | rest] = rows

      {heads, tails} =
        Enum.map(row, fn cell ->
          {head, tail} = split_cell(cell, available)
          {%{head | rowspan: 1}, tail}
        end)
        |> Enum.unzip()

      {[heads], heights([heads]), [tails | rest]}
    else
      {first, [next | rest]} = Enum.split(rows, count)
      sizes = Enum.take(heights, count)
      {head, carry} = split_spans(first, sizes, count)
      {head, sizes, [Enum.sort_by(carry ++ next, & &1.column) | rest]}
    end
  end

  # At a page boundary inside a rowspan, carry the remaining lines to
  # the same column on the next page, retaining backgrounds and links.
  defp split_spans(rows, sizes, count) do
    {head, {_, _, carry}} =
      Enum.zip(rows, sizes)
      |> Enum.map_reduce({Enum.sum(sizes), count, []}, fn {cells, height}, {room, span, carry} ->
        {cells, carry} =
          Enum.map_reduce(cells, carry, fn
            cell, acc when cell.rowspan > span ->
              {top, bottom} = split_cell(cell, room)
              bottom = %{bottom | rowspan: cell.rowspan - span}
              {%{top | rowspan: span}, [bottom | acc]}

            cell, acc ->
              {cell, acc}
          end)

        {cells, {room - height, span - 1, carry}}
      end)

    {head, carry}
  end

  defp split_cell(%{inner: inner} = cell, height) do
    available = height - 2 * cell.padding

    cond do
      inner.height <= available + @epsilon ->
        blank = cell |> Map.delete(:inner) |> Map.merge(%{lines: [], count: 0})
        {cell, blank}

      first_height(cell) > available + @epsilon ->
        raise ArgumentError, "page needs room for nested table labels and the first line of data"

      true ->
        {head, sizes, tail} =
          split(inner.rows, inner.heights, available - inner.table.header_height)

        {%{cell | inner: inner_fragment(inner.table, head, sizes, inner.repeat)},
         %{cell | inner: inner_fragment(inner.table, tail, heights(tail), true)}}
    end
  end

  defp split_cell(cell, height) do
    fits = floor((height - 2 * cell.padding + @epsilon) / cell.style.leading)

    if fits < 0 or (fits < 1 and cell.count > 0),
      do:
        raise(
          ArgumentError,
          "page needs room for the header and a row of text, including any section heading"
        )

    count = min(max(fits, 0), cell.count)
    {first, rest} = Enum.split(cell.lines, count)
    {%{cell | lines: first, count: count}, %{cell | lines: rest, count: cell.count - count}}
  end

  defp draw_rows(doc, table, rows, heights, header? \\ false) do
    edges = [doc.cursor | Enum.scan(heights, doc.cursor, &+/2)] |> List.to_tuple()

    cells =
      for {row, i} <- Enum.with_index(rows), cell <- row do
        {%{cell | x: doc.left + cell.x}, elem(edges, i), elem(edges, i + cell.rowspan)}
      end

    doc = Enum.reduce(cells, doc, &background/2)
    doc = Enum.reduce(cells, doc, &borders(&2, table, &1, header?))
    doc = Enum.reduce(cells, doc, &draw_cell/2)
    %{doc | cursor: elem(edges, tuple_size(edges) - 1)}
  end

  defp background({%{fill: nil}, _, _}, doc), do: doc

  defp background({cell, top, bottom}, doc) do
    path = Layout.rect_path(doc, cell.x, top, cell.width, bottom - top)
    Layout.paint(doc, path, cell.fill, nil, 1, nil)
  end

  defp borders(doc, table, {cell, top, bottom}, header?) do
    x = cell.x
    right = x + cell.width

    stroke = fn d, x1, y1, x2, y2 ->
      Layout.line(d, x1, y1, x2, y2, table.border_color, table.border_width)
    end

    doc =
      if table.borders in [:all, :horizontal],
        do: stroke.(doc, x, bottom, right, bottom),
        else: doc

    doc = if table.borders == :all and header?, do: stroke.(doc, x, top, right, top), else: doc

    if table.borders in [:all, :vertical] do
      doc = if cell.column == 0, do: stroke.(doc, x, top, x, bottom), else: doc
      stroke.(doc, right, top, right, bottom)
    else
      doc
    end
  end

  defp draw_cell({cell, top, bottom}, doc) do
    doc =
      if doc.debug, do: Debug.box(doc, :cell, cell.x, top, cell.width, bottom - top), else: doc

    extra = bottom - top - 2 * cell.padding - content_height(cell)

    offset =
      case cell.valign do
        :top -> 0
        :middle -> extra / 2
        :bottom -> extra
      end

    draw_content(doc, cell, top + cell.padding + offset)
  end

  defp draw_content(doc, %{inner: inner} = cell, top) do
    table = inner.table
    extra = cell.width - 2 * cell.padding - table.width

    offset =
      case cell.style.align do
        :right -> extra
        :center -> extra / 2
        _ -> 0
      end

    drawn =
      %{doc | left: cell.x + cell.padding + offset, cursor: top}
      |> draw_band(table, table.header, table.header_height, inner.repeat)
      |> draw_rows(table, inner.rows, inner.heights)

    %{drawn | left: doc.left, cursor: doc.cursor}
  end

  defp draw_content(doc, cell, top) do
    style = cell.style
    baseline = top + style.size
    box = cell.width - 2 * cell.padding

    Enum.reduce(Enum.with_index(cell.lines), doc, fn {line, i}, page ->
      Layout.draw_text_line(
        page,
        line,
        style,
        cell.x + cell.padding,
        baseline + i * style.leading,
        box
      )
    end)
  end
end
