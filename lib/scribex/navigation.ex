defmodule Scribex.Navigation do
  @moduledoc false
  alias Scribex.{InlineText, Layout, Page, Tagging, Theme}

  def contents_options(false, _), do: false
  def contents_options(true, theme), do: contents_options([], theme)

  def contents_options(opts, theme) when is_list(opts) do
    opts = Theme.options(theme, opts, [:font, :fallback, :size, :leading, :color, :direction])

    opts =
      Keyword.validate!(opts, [
        :font,
        :fallback,
        :direction,
        :size,
        :leading,
        :color,
        title: "Contents",
        indent: 14
      ])

    opts = Keyword.update!(opts, :indent, &Theme.points(theme, &1))
    Scribex.Bidi.direction!(Keyword.get(opts, :direction, :logical))
    title!(opts[:title])

    unless is_number(opts[:indent]) and opts[:indent] >= 0,
      do: raise(ArgumentError, "contents indentation must be nonnegative")

    opts
  end

  def contents_options(_, _),
    do: raise(ArgumentError, "table_of_contents expects a boolean or options")

  defp id!("scribex:" <> _),
    do: raise(ArgumentError, "the scribex: destination prefix is reserved")

  defp id!(id), do: nonempty!(id, "destination ID")
  defp title!(title), do: nonempty!(title, "bookmark title")

  defp nonempty!(text, label) do
    unless is_binary(text) and String.valid?(text) and String.trim(text) != "" and
             not String.contains?(text, "\0"),
           do: raise(ArgumentError, "#{label} must be a nonempty UTF-8 string")

    text
  end

  def target!("#" <> id), do: {:dest, id!(id)}
  def target!({:dest, id}), do: {:dest, id!(id)}
  def target!({:page, n}) when is_integer(n) and n > 0, do: {:page, n}
  def target!({:page, _}), do: raise(ArgumentError, "page links require a positive integer")
  def target!(uri), do: InlineText.uri!(uri)

  def name({:page, n}), do: "scribex:page:#{n}"
  def name({:dest, id}), do: id

  def link(doc, link, rect, path) do
    target = if is_map(link), do: link.target, else: link

    if doc.pdfa && is_binary(target) && byte_size(target) > 32_767,
      do: raise(ArgumentError, "PDF/A URI exceeds 32767 bytes")

    # A repeated table band is painted as an artifact. Its live links
    # still refer to the original header's Link element.
    item = if is_map(link), do: Map.put(link, :structure, path || [link.element]), else: link
    targets = if is_tuple(target), do: MapSet.put(doc.targets, target), else: doc.targets
    %{doc | links: [{item, rect} | doc.links], targets: targets}
  end

  def entry(text, opts) do
    id = if Keyword.has_key?(opts, :id), do: id!(opts[:id])

    title =
      case Keyword.get(opts, :bookmark, false) do
        false -> nil
        true -> title!(plain_text(text))
        title -> title!(title)
      end

    if is_nil(title) and Keyword.has_key?(opts, :level),
      do: raise(ArgumentError, "level requires a bookmark")

    level = Keyword.get(opts, :level, 1)

    unless is_integer(level) and level > 0,
      do: raise(ArgumentError, "bookmark level must be a positive integer")

    if id || title, do: {id, title, level}
  end

  defp plain_text(text) when is_binary(text), do: text

  defp plain_text(spans) when is_list(spans) do
    Enum.map_join(spans, fn
      {text, _} when is_binary(text) -> text
      text when is_binary(text) -> text
      _ -> raise ArgumentError, "invalid bookmark span"
    end)
  end

  defp plain_text(_), do: raise(ArgumentError, "expected bookmark text")

  def place(doc, nil), do: doc

  def place(%{group: {:positioned, _, _}}, _),
    do: raise(ArgumentError, "destinations require a flow position")

  def place(doc, {id, title, level}) do
    if doc.pdfa do
      if id, do: Scribex.PDFA.check_string!(id, "destination")
      if title, do: Scribex.PDFA.check_string!(title, "bookmark")
    end

    mark = %{
      id: id,
      title: title,
      level: level,
      page: doc.page_index,
      left: doc.left,
      top: doc.height - doc.cursor
    }

    %{doc | marks: [mark | doc.marks]}
  end

  # Finalize after the last body page. This allows links to point forward
  # even when the source page's annotations have already been streamed.
  def prepare(doc) do
    marks = Enum.reverse(doc.marks)
    bookmarks = for mark <- marks, mark.title != nil, do: mark

    _last_level =
      Enum.reduce(bookmarks, 0, fn bookmark, previous ->
        if bookmark.level > previous + 1,
          do: raise(ArgumentError, "bookmark levels cannot skip a parent")

        bookmark.level
      end)

    destinations =
      Enum.reduce(marks, %{}, fn
        %{id: nil}, names ->
          names

        mark, names ->
          if Map.has_key?(names, mark.id),
            do: raise(ArgumentError, "duplicate destination #{inspect(mark.id)}")

          Map.put(names, mark.id, mark)
      end)

    {contents, used, destinations} = contents(doc, bookmarks, destinations)
    offset = length(contents)
    layouts = List.duplicate(doc.initial_layout, offset) ++ Enum.reverse(doc.layouts)
    page_layouts = List.to_tuple(layouts)

    names =
      Map.new(destinations, fn {id, mark} -> {id, {mark.page + offset, mark.left, mark.top}} end)

    names =
      Enum.reduce(doc.targets, names, fn
        {:dest, id}, names ->
          unless Map.has_key?(names, id),
            do: raise(ArgumentError, "unknown destination #{inspect(id)}")

          names

        {:page, n} = target, names ->
          if n > doc.page_index + offset, do: raise(ArgumentError, "unknown page #{n}")
          layout = elem(page_layouts, n - 1)
          Map.put(names, name(target), {n, layout.left, layout.height})
      end)

    bookmarks = Enum.map(bookmarks, &%{&1 | page: &1.page + offset})

    {%{doc | used: used}, contents,
     %{names: names, bookmarks: bookmarks, layouts: layouts, front: offset}}
  end

  defp contents(%{table_of_contents: false} = doc, _, names), do: {[], doc.used, names}
  defp contents(doc, [], names), do: {[], doc.used, names}

  defp contents(doc, bookmarks, names) do
    opts = doc.table_of_contents
    style = Layout.style(doc, opts)

    page =
      %{
        doc
        | layouts: [],
          finished: [],
          output: nil,
          ops: [],
          links: [],
          page_index: 1,
          marks: [],
          targets: MapSet.new()
      }
      |> Page.start(doc.initial_layout)

    title = [
      tag: :h1,
      font: Keyword.get(opts, :font, :helvetica_bold),
      fallback: Keyword.get(opts, :fallback, []),
      direction: Keyword.get(opts, :direction, :logical),
      size: style.size * 1.4,
      leading: style.leading * 1.6,
      color: Keyword.get(opts, :color, "#18232C")
    ]

    page = Layout.paragraph(page, opts[:title], title)

    {entries, names} =
      Enum.map_reduce(Enum.with_index(bookmarks, 1), names, fn {mark, i}, names ->
        id = mark.id || "scribex:bookmark:#{i}"
        {%{mark | id: id}, Map.put(names, id, mark)}
      end)

    # Count the contents pages with the exact same wrapping used for drawing.
    # A wider page number at a power of ten may require another pass.
    digits = max(2, byte_size(Integer.to_string(doc.page_index)))
    rendered = render_contents(page, entries, style, opts[:indent], doc.page_index, digits)
    {Enum.reverse([{rendered.ops, rendered.links} | rendered.finished]), rendered.used, names}
  end

  defp render_contents(page, entries, style, indent, body_count, digits) do
    number_width = digits * style.size

    rows =
      Enum.map(entries, fn mark ->
        x = page.left + (mark.level - 1) * indent
        width = page.width - page.left - x - number_width - style.size
        if width <= 0, do: raise(ArgumentError, "contents indentation leaves no room for text")
        title = String.replace(mark.title, ~r/\s+/u, " ")
        {mark, x, Layout.lines(title, width, style)}
      end)

    if style.leading > Layout.capacity(page),
      do: raise(ArgumentError, "contents line exceeds page height")

    count = contents_rows(page, rows, style, nil).page_index
    required = byte_size(Integer.to_string(body_count + count))

    if required > digits do
      render_contents(page, entries, style, indent, body_count, required)
    else
      contents_rows(page, rows, style, count)
    end
  end

  defp contents_rows(page, rows, style, offset) do
    Enum.reduce(rows, page, fn {mark, x, lines}, page ->
      link = Tagging.link(page, {:dest, mark.id}, mark.title)
      path = Tagging.link_path(link, Tagging.text(page, :p))
      style = Map.put(style, :structure, path)
      height = length(lines) * style.leading
      page = if height <= Layout.capacity(page), do: Layout.ensure_room(page, height), else: page

      Enum.reduce(Enum.with_index(lines), page, fn {line, i}, page ->
        page = Layout.ensure_room(page, style.leading)

        page =
          if offset do
            number = if i == 0, do: mark.page + offset
            contents_line(page, style, x, line, number, link)
          else
            page
          end

        %{page | cursor: page.cursor + style.leading}
      end)
    end)
  end

  defp contents_line(page, style, x, line, number, target) do
    right = page.width - page.left
    top = page.height - page.cursor
    baseline = page.cursor + style.size
    page = Layout.draw_text_line(page, line, style, x, baseline, 0)

    page =
      if number do
        glyphs = Layout.single_line(Integer.to_string(number), style)
        Layout.draw_text_line(page, glyphs, %{style | align: :right}, right, baseline, 0)
      else
        page
      end

    link(page, target, [x, top - style.leading, right, top], style.structure)
  end
end
