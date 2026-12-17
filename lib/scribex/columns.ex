defmodule Scribex.Columns do
  @moduledoc false
  alias Scribex.{Debug, Layout}

  def draw(%{group: {:positioned, _, _}}, _, _, _),
    do: raise(ArgumentError, "columns require flow layout")

  def draw(%{columns: columns}, _, _, _) when not is_nil(columns),
    do: raise(ArgumentError, "column layouts cannot be nested")

  def draw(doc, spec, opts, build) do
    opts = Keyword.validate!(opts, gap: 16)
    gap = Scribex.Theme.points(doc.theme, opts[:gap])
    unless is_number(gap) and gap >= 0, do: raise(ArgumentError, "column gap must be nonnegative")

    case {spec, build} do
      {count, callback} when is_integer(count) and count > 0 and is_function(callback, 1) ->
        width = available(doc, count, gap) / count

        flow = %{
          token: make_ref(),
          width: width,
          step: width + gap,
          count: count,
          first: doc.left,
          index: 0,
          top: doc.cursor,
          bottom: doc.cursor
        }

        result = run(doc, flow, callback)

        %{
          result
          | left: doc.left,
            columns: nil,
            cursor: max(result.cursor, result.columns.bottom)
        }

      {weights, callbacks} when is_list(weights) and is_list(callbacks) ->
        independent(doc, weights, callbacks, gap)

      _ ->
        raise ArgumentError,
              "expected a column count and one callback or relative widths and a callback per column"
    end
  end

  defp available(doc, count, gap) do
    room = Layout.width(doc) - gap * (count - 1)
    if room <= 0, do: raise(ArgumentError, "gaps must leave room for the columns")
    room
  end

  defp run(doc, columns, callback) do
    token = columns.token

    case callback.(%{doc | columns: columns}) do
      %Scribex{columns: %{token: ^token}} = result -> Debug.column(result)
      _ -> raise ArgumentError, "column callback must return the supplied document pipeline"
    end
  end

  def next(%{columns: %{step: _}} = doc), do: advance(doc, 0)
  def next(_), do: raise(ArgumentError, "next_column requires continuous columns")

  def advance(%{group: {:positioned, _, _}} = doc, _), do: Layout.new_page(doc)

  def advance(%{columns: %{step: step} = flow} = doc, needed) do
    if flow.index + 1 < flow.count and flow.top + needed <= Layout.body_bottom(doc) + 1.0e-8 do
      doc = Debug.column(doc)
      index = flow.index + 1
      flow = %{flow | index: index, bottom: max(flow.bottom, doc.cursor)}
      %{doc | left: flow.first + index * step, cursor: flow.top, columns: flow}
    else
      Layout.new_page(doc)
    end
  end

  def advance(doc, _), do: Layout.new_page(doc)

  def reset(%{columns: %{first: left} = flow} = page) do
    %{page | left: left, columns: %{flow | index: 0, top: page.cursor, bottom: page.cursor}}
  end

  def reset(%{columns: %{top: _} = flow} = page),
    do: %{page | columns: %{flow | top: page.cursor}}

  def reset(page), do: page

  # Each callback starts at the same cursor. Lay it out once on detached
  # pages, carrying resource assignments forward, then merge by page number.
  def independent(doc, weights, callbacks, gap, valign \\ :top, unit \\ nil) do
    unless is_list(weights) and weights != [] and Enum.all?(weights, &(is_number(&1) and &1 > 0)),
      do: raise(ArgumentError, "column weights must be positive numbers")

    unless length(weights) == length(callbacks) and Enum.all?(callbacks, &is_function(&1, 1)),
      do: raise(ArgumentError, "expected one callback per column")

    unit = unit || available(doc, length(weights), gap) / Enum.sum(weights)
    initial = {doc, doc.left, [], {doc.page_index, doc.cursor}}

    {state, _, cells, {last, cursor}} =
      Enum.zip(weights, callbacks)
      |> Enum.reduce(initial, fn {weight, callback}, {state, x, cells, deepest} ->
        width = unit * weight

        blank = %{
          %{Layout.copy_resources(doc, state) | marks: [], targets: state.targets}
          | left: x,
            cursor: doc.cursor,
            page_index: doc.page_index,
            finished: [],
            output: nil,
            ops: [],
            links: []
        }

        column = run(blank, %{token: make_ref(), width: width, top: blank.cursor}, callback)
        cell = Map.take(column, [:page_index, :cursor, :ops, :links, :marks, :finished])

        {column, x + width + gap, [cell | cells],
         max(deepest, {column.page_index, column.cursor})}
      end)

    page = %{Layout.copy_resources(doc, state) | targets: state.targets}
    cells = Enum.reverse(cells)

    if last == doc.page_index and valign != :top do
      Enum.reduce(cells, page, fn cell, page ->
        slack = cursor - cell.cursor
        shift = if valign == :middle, do: -slack / 2, else: -slack
        Layout.place_content(page, cell, 0, shift)
      end)
    else
      merge(page, cells, last)
    end
    |> Map.put(:cursor, cursor)
  end

  defp merge(doc, cells, last) do
    pages = Enum.reduce(cells, %{}, &merge_pages/2)
    marks = cells |> Enum.reverse() |> Enum.flat_map(& &1.marks)

    # A row's enclosing container places each page separately, translating
    # only that page's destinations. Ordinary columns keep callback order.
    {doc, by_page} =
      if match?(%{container: _}, doc.columns),
        do: {doc, Enum.group_by(marks, & &1.page)},
        else: {%{doc | marks: marks ++ doc.marks}, %{}}

    Enum.reduce(doc.page_index..last, doc, fn index, page ->
      page = if index == doc.page_index, do: page, else: Layout.new_page(page)
      {ops, links} = Map.fetch!(pages, index)

      %{
        page
        | ops: ops ++ page.ops,
          links: links ++ page.links,
          marks: Map.get(by_page, index, []) ++ page.marks
      }
    end)
  end

  defp merge_pages(column, pages) do
    [{column.ops, column.links} | column.finished]
    |> Enum.with_index()
    |> Enum.reduce(pages, fn {{ops, links}, offset}, acc ->
      Map.update(acc, column.page_index - offset, {ops, links}, fn {previous, targets} ->
        {ops ++ previous, links ++ targets}
      end)
    end)
  end
end
