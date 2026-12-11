defmodule Scribex.Layout do
  @moduledoc false
  alias Scribex.{Font, InlineText}

  def number(n) when is_integer(n), do: Integer.to_string(n)
  def number(n) when is_float(n), do: :erlang.float_to_binary(n, [:compact, decimals: 5])

  def positive!(n, _) when is_number(n) and n > 0, do: n
  def positive!(n, name), do: raise(ArgumentError, "#{name} must be positive, got #{inspect(n)}")

  def color(<<"#", hex::binary-size(6)>>) do
    case Base.decode16(hex, case: :mixed) do
      {:ok, <<r, g, b>>} -> color({r, g, b})
      :error -> raise ArgumentError, "invalid RGB color"
    end
  end

  def color({r, g, b}) when r in 0..255 and g in 0..255 and b in 0..255,
    do: Enum.map_join([r, g, b], " ", &number(&1 / 255))

  def color(_),
    do: raise(ArgumentError, "expected #RRGGBB or an RGB tuple of integers from 0 to 255")

  def new_page(%{output: nil} = doc),
    do: %{
      doc
      | finished: [{doc.ops, doc.links} | doc.finished],
        ops: [],
        links: [],
        cursor: body_top(doc)
    }

  def new_page(doc), do: Scribex.Writer.flush_page(doc)
  def op(doc, command), do: %{doc | ops: [command | doc.ops]}
  def width(doc), do: doc.width - 2 * doc.left
  def body_top(doc), do: doc.top + elem(doc.header, 0)
  def body_bottom(doc), do: doc.height - doc.top - elem(doc.footer, 0)
  def remaining(doc), do: body_bottom(doc) - doc.cursor
  def capacity(doc), do: body_bottom(doc) - body_top(doc)

  def style(doc, opts) do
    font = Keyword.get(opts, :font, :helvetica)
    size = positive!(Keyword.get(opts, :size, 11), :size)
    leading = positive!(Keyword.get(opts, :leading, size * 1.4), :leading)
    if leading < size, do: raise(ArgumentError, "leading must be at least the font size")
    align = Keyword.get(opts, :align, :left)
    unless align in [:left, :center, :right], do: raise(ArgumentError, "invalid alignment")

    %{
      key: font,
      link: nil,
      font: Font.lookup!(doc, font),
      size: size,
      leading: leading,
      color: color(Keyword.get(opts, :color, "#18232C")),
      align: align
    }
  end

  def single_line(text, font) do
    case Font.lines(text) do
      [line] -> Font.glyphs(line, font)
      _ -> raise ArgumentError, "use paragraph/3 for multiline text"
    end
  end

  def lines(text, box, style) do
    max_units = box * 1000 / style.size

    text
    |> Font.lines()
    |> Enum.flat_map(fn line -> wrap_line(Font.glyphs(line, style.font), max_units) end)
  end

  defp wrap_line(glyphs, max_units) do
    [first | rest] = wrap(glyphs, max_units, [], 0, nil)
    [first | trim_blank_continuations(rest)]
  end

  # A soft wrap can leave ordinary spaces beyond the last visible glyph.
  # Keep the first line so an explicit newline still consumes vertical space.
  defp trim_blank_continuations([]), do: []

  defp trim_blank_continuations(lines) do
    lines
    |> Enum.reverse()
    |> Enum.drop_while(fn line -> Enum.all?(line, fn {cp, _, _} -> cp == 32 end) end)
    |> Enum.reverse()
  end

  # A break remembers the line and input suffix at the last ordinary space.
  # NBSP has an advance like any other glyph and is never a preferred break.
  defp wrap([], _, rev, _, _), do: [Enum.reverse(rev)]

  defp wrap([{cp, _, w} = g | rest] = input, limit, rev, used, break) do
    cond do
      used + w <= limit + 1.0e-8 ->
        next_break = if cp == 32 and rev != [], do: {rev, rest}, else: break
        wrap(rest, limit, [g | rev], used + w, next_break)

      rev == [] ->
        raise ArgumentError, "column is narrower than one glyph (U+#{Integer.to_string(cp, 16)})"

      cp == 32 ->
        [Enum.reverse(rev) | wrap(rest, limit, [], 0, nil)]

      break != nil ->
        {head, tail} = break
        [Enum.reverse(head) | wrap(tail, limit, [], 0, nil)]

      true ->
        [Enum.reverse(rev) | wrap(input, limit, [], 0, nil)]
    end
  end

  def advance(glyphs, size),
    do: Enum.reduce(glyphs, 0, fn {_, _, w}, acc -> acc + w end) * size / 1000

  # x and baseline are in points from the top left.
  def draw(doc, [], _style, _x, _baseline, _box), do: doc

  def draw(doc, glyphs, style, x, baseline, box) do
    key = style.key
    {tag, state} = Map.get_lazy(doc.used, key, fn -> {"F#{map_size(doc.used) + 1}", %{}} end)
    {bytes, state} = Font.encode(glyphs, style.font, state)

    x = aligned_x(x, box, glyphs, style)

    command = [
      "q ",
      style.color,
      " rg BT /",
      tag,
      " ",
      number(style.size),
      " Tf ",
      number(x),
      " ",
      number(doc.height - baseline),
      " Td <",
      Base.encode16(bytes),
      "> Tj ET Q\n"
    ]

    op(%{doc | used: Map.put(doc.used, key, {tag, state})}, command)
  end

  def paragraph(doc, text, opts) do
    style = style(doc, opts)
    box = positive!(Keyword.get(opts, :width, width(doc)), :width)

    if box > width(doc) or style.leading > capacity(doc),
      do: raise(ArgumentError, "paragraph does not fit the page")

    text
    |> paragraph_lines(box, style, doc)
    |> Enum.reduce(doc, fn
      :page_break, page ->
        new_page(page)

      glyphs, page ->
        page = ensure_room(page, style.leading)
        page = draw_text_line(page, glyphs, style, page.left, page.cursor + style.size, box)
        %{page | cursor: page.cursor + style.leading}
    end)
  end

  defp paragraph_lines(text, box, style, _) when is_binary(text) do
    text
    |> String.splitter("\f")
    |> Stream.map(&lines(&1, box, style))
    |> Stream.intersperse([:page_break])
    |> Stream.concat()
  end

  defp paragraph_lines(spans, box, base, doc) do
    max_units = box * 1000 / base.size

    spans
    |> InlineText.logical_lines(fn opts ->
      Enum.reduce(opts, base, fn
        {:font, key}, s -> %{s | key: key, font: Font.lookup!(doc, key)}
        {:color, value}, s -> %{s | color: color(value)}
        {:link, uri}, s -> %{s | link: InlineText.uri!(uri)}
      end)
    end)
    |> Stream.flat_map(fn {glyphs, ending} ->
      lines = wrap_line(glyphs, max_units)
      if ending == :page, do: lines ++ [:page_break], else: lines
    end)
  end

  defp aligned_x(x, _, _, %{align: :left}), do: x

  defp aligned_x(x, box, glyphs, %{align: :right, size: size}),
    do: x + box - advance(glyphs, size)

  defp aligned_x(x, box, glyphs, %{align: :center, size: size}),
    do: x + (box - advance(glyphs, size)) / 2

  defp draw_text_line(doc, [{_, {_, _}, _} | _] = line, style, x, baseline, box) do
    x = aligned_x(x, box, line, style)

    {doc, _} =
      line
      |> Enum.chunk_by(fn {_, {style, _}, _} -> style end)
      |> Enum.reduce({doc, x}, fn [{_, {run_style, _}, _} | _] = run, {page, x} ->
        glyphs = Enum.map(run, fn {cp, {_, id}, w} -> {cp, id, w} end)
        page = draw(page, glyphs, %{run_style | align: :left}, x, baseline, 0)
        right = x + advance(glyphs, style.size)

        page =
          if run_style.link && right > x do
            top = page.height - baseline + style.size
            link = {run_style.link, [x, top - style.leading, right, top]}
            %{page | links: [link | page.links]}
          else
            page
          end

        {page, right}
      end)

    doc
  end

  defp draw_text_line(doc, line, style, x, baseline, box) do
    draw(doc, line, style, x, baseline, box)
  end

  def table(doc, columns, rows, opts) do
    if columns == [], do: raise(ArgumentError, "table needs at least one column")

    columns =
      Enum.map(columns, fn
        {label, w} -> {label, w, Keyword.get(opts, :align, :left)}
        {label, w, align} when align in [:left, :right, :center] -> {label, w, align}
        spec -> raise ArgumentError, "invalid column #{inspect(spec)}"
      end)

    titles = Enum.map(columns, &elem(&1, 0))
    widths = Enum.map(columns, &elem(&1, 1))
    pad = positive!(Keyword.get(opts, :padding, 5), :padding)

    if Enum.any?(widths, &(not is_number(&1) or &1 <= pad * 2)) or
         Enum.sum(widths) > width(doc) + 1.0e-8,
       do: raise(ArgumentError, "column widths must fit the page and leave room for text")

    body = style(doc, opts)

    header =
      style(
        doc,
        Keyword.merge(opts,
          font:
            Keyword.get(
              opts,
              :header_font,
              if(is_map(body.font), do: body.key, else: :helvetica_bold)
            ),
          color: "#FFFFFF"
        )
      )

    row = prepare(doc, titles, widths, header, pad)
    heading = table_heading(doc, opts[:heading], Enum.sum(widths))
    header_height = row.count * header.leading + 2 * pad

    table = %{
      heading: heading,
      widths: widths,
      alignments: Enum.map(columns, &elem(&1, 2)),
      pad: pad,
      body: body,
      header: header,
      labels: row,
      header_height: header_height,
      header_color: color(Keyword.get(opts, :header_fill, "#233C50"))
    }

    if header_height > capacity(doc),
      do: raise(ArgumentError, "table header is taller than the page")

    {doc, started?} =
      rows
      |> Stream.with_index(1)
      |> Enum.reduce({doc, false}, fn {cells, index}, {d, started?} ->
        unless is_list(cells) and length(cells) == length(widths),
          do: raise(ArgumentError, "wrong cell count in row #{index}")

        row = prepare(d, cells, widths, body, pad)
        first_heading = if started?, do: 0, else: heading.height

        full =
          floor((capacity(d) - first_heading - header_height - 2 * pad + 1.0e-8) / body.leading)

        if full < 1,
          do:
            raise(
              ArgumentError,
              "page needs room for the header and a row of text, including any section heading"
            )

        needed = min(full, row.count) * body.leading + 2 * pad

        d =
          cond do
            not started? -> start_table(d, table, needed)
            remaining(d) + 1.0e-8 < needed -> draw_header(new_page(d), table)
            true -> d
          end

        {draw_fragments(d, row, table), true}
      end)

    if started?, do: doc, else: start_table(doc, table, 0)
  end

  defp table_heading(_, nil, _), do: %{height: 0, lines: []}

  defp table_heading(doc, {text, opts}, box) when is_binary(text) or is_list(text) do
    opts = Keyword.validate!(opts, [:font, :size, :color, :leading, :align])
    style = style(doc, Keyword.merge([font: :helvetica_bold], opts))
    lines = fixed_lines(text, box, style, doc)
    %{height: length(lines) * style.leading, lines: lines, style: style}
  end

  defp table_heading(doc, text, box) when is_binary(text) or is_list(text),
    do: table_heading(doc, {text, []}, box)

  defp table_heading(_, _, _),
    do: raise(ArgumentError, "expected heading text or {text, options}")

  defp start_table(doc, t, first_row_height) do
    needed = t.heading.height + t.header_height + first_row_height

    if needed > capacity(doc) + 1.0e-8,
      do: raise(ArgumentError, "table heading and header must fit on one page")

    doc = ensure_room(doc, needed)

    doc =
      Enum.reduce(t.heading.lines, doc, fn line, page ->
        style = t.heading.style

        page =
          draw_text_line(
            page,
            line,
            style,
            page.left,
            page.cursor + style.size,
            Enum.sum(t.widths)
          )

        %{page | cursor: page.cursor + style.leading}
      end)

    draw_header(doc, t)
  end

  defp prepare(doc, cells, widths, style, pad) do
    columns =
      Enum.zip_with(cells, widths, fn value, w ->
        # Keep String.Chars conversion for ordinary cells, including charlists and nested chardata.
        if is_list(value) and Enum.any?(value, &is_tuple/1) do
          fixed_lines(value, w - 2 * pad, style, doc)
        else
          lines(to_string(value), w - 2 * pad, style)
        end
      end)

    %{columns: columns, count: columns |> Enum.map(&length/1) |> Enum.max()}
  end

  defp fixed_lines(text, box, style, doc) do
    lines = text |> paragraph_lines(box, style, doc) |> Enum.to_list()
    if :page_break in lines, do: raise(ArgumentError, "form feeds cannot occur inside table text")
    lines
  end

  defp ensure_room(doc, height),
    do: if(remaining(doc) + 1.0e-8 < height, do: new_page(doc), else: doc)

  def flow_block(doc, height, draw) do
    positive!(height, :height)
    if height > capacity(doc), do: raise(ArgumentError, "block is taller than the content area")
    page = ensure_room(doc, height)
    drawn = draw_positioned(page, page.cursor, draw, "flow block")
    %{drawn | cursor: page.cursor + height}
  end

  def draw_positioned(page, y, draw, name) do
    drawn = draw.(page, page.left, y)

    unless is_struct(drawn, Scribex) and drawn.cursor == page.cursor and
             drawn.finished === page.finished and drawn.output === page.output,
           do: raise(ArgumentError, "#{name} must return the page with only positioned drawing")

    drawn
  end

  defp draw_header(doc, t),
    do: draw_row(doc, t.labels.columns, t.header_height, t.header, t, t.header_color)

  defp draw_fragments(doc, row, t) do
    fits = floor((remaining(doc) - 2 * t.pad + 1.0e-8) / t.body.leading)
    count = min(row.count, fits)
    {heads, tails} = row.columns |> Enum.map(&Enum.split(&1, count)) |> Enum.unzip()
    doc = draw_row(doc, heads, count * t.body.leading + 2 * t.pad, t.body, t, nil)

    if count == row.count,
      do: doc,
      else:
        draw_fragments(
          draw_header(new_page(doc), t),
          %{columns: tails, count: row.count - count},
          t
        )
  end

  defp draw_row(doc, cells, height, style, t, fill) do
    y = doc.cursor
    w = Enum.sum(t.widths)

    doc =
      if fill,
        do: paint(doc, rect_path(doc, doc.left, y, w, height), fill, nil, 1, nil),
        else: doc

    doc = line(doc, doc.left, y + height, doc.left + w, y + height, "0.78 0.81 0.83", 0.5)

    {doc, _} =
      Enum.zip([cells, t.widths, t.alignments])
      |> Enum.reduce({doc, doc.left}, fn {lines, width, align}, {d, x} ->
        style = %{style | align: align}

        {d, _} =
          Enum.reduce(lines, {d, y + t.pad + style.size}, fn glyphs, {d, baseline} ->
            {draw_text_line(d, glyphs, style, x + t.pad, baseline, width - 2 * t.pad),
             baseline + style.leading}
          end)

        {d, x + width}
      end)

    %{doc | cursor: y + height}
  end

  def line(doc, x1, y1, x2, y2, stroke, weight, dash \\ nil) do
    path = [point(doc, {x1, y1}), "m ", point(doc, {x2, y2}), "l "]
    paint(doc, path, nil, stroke, weight, dash)
  end

  def rect_path(doc, x, y, w, h) do
    [point(doc, {x, y + h}), number(w), " ", number(h), " re "]
  end

  # Control point distance for a cubic approximation of a quarter circle.
  @quarter_circle 4 * (:math.sqrt(2) - 1) / 3

  def circle_path(doc, x, y, r) when is_number(x) and is_number(y) do
    k = r * @quarter_circle

    [
      point(doc, {x, y - r}),
      "m ",
      cubic(doc, {x + k, y - r}, {x + r, y - k}, {x + r, y}),
      cubic(doc, {x + r, y + k}, {x + k, y + r}, {x, y + r}),
      cubic(doc, {x - k, y + r}, {x - r, y + k}, {x - r, y}),
      cubic(doc, {x - r, y - k}, {x - k, y - r}, {x, y - r}),
      "h "
    ]
  end

  def circle_path(_, _, _, _),
    do: raise(ArgumentError, "circle center must have numeric coordinates")

  defp cubic(doc, control1, control2, endpoint),
    do: [point(doc, control1), point(doc, control2), point(doc, endpoint), "c "]

  def polygon_path(doc, [first, second, third | rest]) when is_list(rest) do
    edges = Enum.map([second, third | rest], fn vertex -> [point(doc, vertex), "l "] end)
    [point(doc, first), "m ", edges, "h "]
  end

  def polygon_path(_, _), do: raise(ArgumentError, "polygon needs at least three {x, y} points")

  def path(doc, [{:move_to, _, _} | _] = commands) when length(commands) > 0,
    do: Enum.map(commands, &path_command(doc, &1))

  def path(_, _),
    do: raise(ArgumentError, "path must be a command list starting with {:move_to, x, y}")

  defp path_command(doc, {:move_to, x, y}), do: [point(doc, {x, y}), "m "]
  defp path_command(doc, {:line_to, x, y}), do: [point(doc, {x, y}), "l "]

  defp path_command(doc, {:curve_to, cx1, cy1, cx2, cy2, x, y}),
    do: cubic(doc, {cx1, cy1}, {cx2, cy2}, {x, y})

  defp path_command(_, :close), do: "h "

  defp path_command(_, command),
    do: raise(ArgumentError, "invalid path command: #{inspect(command)}")

  defp point(doc, {x, y}) when is_number(x) and is_number(y),
    do: [number(x), " ", number(doc.height - y), " "]

  defp point(_, _), do: raise(ArgumentError, "expected a numeric {x, y} point")

  def paint(doc, path, fill, stroke, weight, dash) do
    operator =
      cond do
        fill && stroke -> "B"
        fill -> "f"
        true -> "S"
      end

    op(doc, [
      "q ",
      if(fill, do: [fill, " rg "], else: []),
      if(stroke, do: [stroke, " RG "], else: []),
      number(weight),
      " w ",
      dash_pattern(dash),
      path,
      operator,
      " Q\n"
    ])
  end

  defp dash_pattern(nil), do: []

  defp dash_pattern({on, off}) when is_number(on) and on > 0 and is_number(off) and off > 0 do
    case {number(on), number(off)} do
      {"0.0", "0.0"} -> raise ArgumentError, "dash lengths round to zero"
      {on, off} -> ["[", on, " ", off, "] 0 d "]
    end
  end

  defp dash_pattern(_),
    do: raise(ArgumentError, "dash must be {on, off} with positive lengths in points")
end
