defmodule Scribex.Layout do
  @moduledoc false
  alias Scribex.{
    Bidi,
    Columns,
    Debug,
    Font,
    Graphics,
    Hyphenation,
    InlineText,
    Navigation,
    Page,
    Tagging,
    TextLayout,
    Theme,
    Typography
  }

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

  def new_page(doc, opts \\ [])

  def new_page(%{group: {:positioned, name, _}}, _),
    do: raise(ArgumentError, "#{name} must return the page with only positioned drawing")

  def new_page(%{group: group}, _) when not is_nil(group),
    do: raise(ArgumentError, "keep_together group must fit on one page without page breaks")

  def new_page(%{columns: %{container: _}} = doc, []), do: Scribex.Container.next(doc)

  def new_page(doc, opts) do
    layout = Page.next(doc, opts)
    doc |> Debug.column() |> finish_page() |> Page.start(layout) |> Columns.reset()
  end

  defp finish_page(%{output: nil} = doc),
    do: %{
      doc
      | finished: [{doc.ops, doc.links} | doc.finished],
        page_index: doc.page_index + 1,
        ops: [],
        links: []
    }

  defp finish_page(doc), do: Scribex.Writer.flush_page(doc)
  def op(doc, command), do: %{doc | ops: [command | doc.ops]}
  defp paint_op(doc, command), do: op(doc, Tagging.artifact(doc.tagged, command))
  def width(%{columns: %{width: width}}), do: width
  def width(doc), do: doc.width - 2 * doc.left
  def body_top(doc), do: doc.top + elem(doc.header, 0)
  def body_bottom(doc), do: doc.height - doc.top - elem(doc.footer, 0)
  def remaining(doc), do: body_bottom(doc) - doc.cursor
  def capacity(doc), do: body_bottom(doc) - body_top(doc)
  def max_capacity(doc), do: max(capacity(doc), capacity(Page.following(doc)))

  def check_height!(doc, height, message, tolerance \\ 1.0e-8) do
    available = max_capacity(doc)

    if height > available + tolerance,
      do: Debug.exceeds!(doc, message, :height, height, available)
  end

  def style(doc, opts) do
    font = Keyword.get(opts, :font, :helvetica)
    size = positive!(Keyword.get(opts, :size, 11), :size)

    leading =
      positive!(Theme.points(doc.theme, Keyword.get(opts, :leading, size * 1.4)), :leading)

    if leading < size, do: raise(ArgumentError, "leading must be at least the font size")
    align = Keyword.get(opts, :align, :left)

    unless align in [:left, :center, :right, :justify],
      do: raise(ArgumentError, "invalid alignment")

    Typography.style(doc, opts, %{
      key: font,
      fallback: [],
      hyphenation: Hyphenation.language!(Keyword.get(opts, :hyphenation, false)),
      direction: Bidi.direction!(Keyword.get(opts, :direction, :logical)),
      kerning: false,
      spacing: 0,
      scale: 1,
      shift: 0,
      underline: false,
      strikethrough: false,
      link: nil,
      font: Font.lookup!(doc, font),
      size: size,
      leading: leading,
      color: Theme.ink(doc.theme, Keyword.get(opts, :color, "#18232C")),
      align: align
    })
  end

  def single_line(text, style) do
    case Font.lines(text) do
      [line] ->
        {base, units} = TextLayout.prepare(line, style.direction, style)
        [glyphs] = wrap(units, :infinity, [], 0, nil)
        TextLayout.visual(glyphs, base)

      _ ->
        raise ArgumentError, "use paragraph/3 for multiline text"
    end
  end

  def lines(text, box, style) do
    max_units = box * 1000 / style.size

    text
    |> Font.lines()
    |> Enum.flat_map(fn line ->
      wrap_line(TextLayout.prepare(line, style.direction, style), max_units, style)
    end)
  end

  def wrap_glyphs(glyphs, max_units),
    do: wrap_line({nil, glyphs}, max_units, %{align: :left, hyphenation: false})

  defp wrap_line({base, glyphs}, max_units, style) do
    glyphs = if style.hyphenation, do: Hyphenation.mark(glyphs, style.hyphenation), else: glyphs
    [first | rest] = wrap(glyphs, max_units, [], 0, nil)
    lines = [first | trim_blank_continuations(rest)]
    lines = if is_nil(base), do: lines, else: Enum.map(lines, &TextLayout.visual(&1, base))
    if style.align == :justify, do: Typography.justify(lines, max_units), else: lines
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

  # A break remembers the line and input suffix at the last fitting opportunity.
  # NBSP has an advance like any other glyph and is never a preferred break.
  defp wrap([], _, rev, _, _), do: [Enum.reverse(rev)]

  # A candidate affects neither the current line nor its kerning unless a
  # later overflow actually selects it. Its own advance must fit as well.
  defp wrap([:hyphen | rest], limit, [_] = rev, used, break),
    do: wrap(rest, limit, rev, used, break)

  defp wrap([:hyphen | rest], limit, [prev | _] = rev, used, break) do
    candidate =
      case Hyphenation.hyphen(prev) do
        nil ->
          break

        {_, _, width} = mark ->
          {adjusted, delta} = TextLayout.adjust(rev, mark)
          if used + delta + width <= limit + 1.0e-8, do: {[mark | adjusted], rest}, else: break
      end

    wrap(rest, limit, rev, used, candidate)
  end

  defp wrap([{cp, _, w} = g | rest] = input, limit, rev, used, break) do
    {adjusted, delta} = TextLayout.adjust(rev, g)
    total = used + delta + w

    cond do
      limit == :infinity or total <= limit + 1.0e-8 ->
        next_break = if cp == 32 and rev != [], do: {rev, rest}, else: break
        wrap(rest, limit, [g | adjusted], total, next_break)

      rev == [] and match?({_, {_, [_, _ | _]}, _}, g) ->
        raise ArgumentError,
              "column is narrower than one grapheme or joined sequence (U+#{Integer.to_string(cp, 16)})"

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
  defp draw_run(doc, glyphs, style, x, baseline, right) do
    key = style.key
    {tag, state} = Map.get_lazy(doc.used, key, fn -> {"F#{map_size(doc.used) + 1}", %{}} end)
    {bytes, state} = Font.encode(glyphs, style.font, state)

    if doc.pdfa && byte_size(bytes) > 32_767,
      do:
        raise(
          ArgumentError,
          "PDF/A text run exceeds 32767 bytes. Wrap the line or split the text"
        )

    baseline = baseline + style.size * style.shift
    size = style.size * style.scale

    command = [
      "q ",
      style.color,
      " rg BT /",
      tag,
      " ",
      number(size),
      " Tf ",
      number(x),
      " ",
      number(doc.height - baseline),
      " Td ",
      Typography.show(bytes, glyphs, style),
      " ET Q\n"
    ]

    doc = op(%{doc | used: Map.put(doc.used, key, {tag, state})}, command)

    doc =
      if style.underline do
        y = baseline + size * 0.1
        line(doc, x, y, right, y, style.color, size * 0.05)
      else
        doc
      end

    if style.strikethrough do
      y = baseline - size * 0.3
      line(doc, x, y, right, y, style.color, size * 0.05)
    else
      doc
    end
  end

  def copy_resources(page, drawn) do
    %{
      page
      | fonts: drawn.fonts,
        used: drawn.used,
        images: drawn.images,
        attachments: drawn.attachments,
        attachment_bytes: drawn.attachment_bytes,
        opacities: drawn.opacities,
        shadings: drawn.shadings,
        gradient_strokes: drawn.gradient_strokes,
        components: drawn.components
    }
  end

  # Build once against a fresh body, isolated from the streaming writer.
  # Translate both page operations and annotation rectangles on placement.
  def keep_together(doc, build) do
    token = make_ref()
    # Measure once on the larger body, then translate onto the chosen page.
    canvas =
      if capacity(doc) < max_capacity(doc),
        do: %{doc | header: doc.initial_layout.header, footer: doc.initial_layout.footer},
        else: doc

    top = body_top(canvas)

    blank = %{
      canvas
      | group: token,
        columns: if(doc.columns, do: %{width: width(doc)}),
        output: nil,
        finished: [],
        ops: [],
        links: [],
        marks: [],
        cursor: top
    }

    group = build.(blank)

    unless is_struct(group, Scribex) and group.group == token,
      do: raise(ArgumentError, "keep_together must return the supplied document pipeline")

    height = group.cursor - top
    page = ensure_room(doc, height)
    placed = place(page, group, page.left - doc.left, top - page.cursor, height)

    if page.debug and height > 0,
      do: Debug.box(placed, :region, page.left, page.cursor, width(page), height),
      else: placed
  end

  # PDF operations use a translation matrix. Annotations and destinations
  # live outside the content stream and need the same offset explicitly.
  def place(page, group, dx, shift, height) do
    page = %{
      copy_resources(page, group)
      | component_refs: group.component_refs,
        targets: group.targets,
        cursor: page.cursor + height
    }

    place_content(page, group, dx, shift)
  end

  def place_content(page, group, dx, shift) do
    links =
      Enum.map(group.links, fn {target, [x, y, right, bottom]} ->
        {target, [x + dx, y + shift, right + dx, bottom + shift]}
      end)

    marks =
      Enum.map(group.marks, fn mark ->
        %{mark | page: page.page_index, top: mark.top + shift, left: mark.left + dx}
      end)

    page = %{page | marks: marks ++ page.marks, links: links ++ page.links}

    translation = [
      "q 1 0 0 1 ",
      number(dx),
      " ",
      number(shift),
      " cm\n"
    ]

    %{page | ops: ["Q\n" | group.ops ++ [translation | page.ops]]}
  end

  def measure_paragraph(doc, text, opts) do
    {lines, style, _box, _reserve} = paragraph_layout(doc, text, opts)
    count = Enum.count(lines, &(&1 != :page_break))
    %{line_count: count, height: count * style.leading}
  end

  defp paragraph_layout(doc, text, opts) do
    style = style(doc, opts)
    box = positive!(Keyword.get(opts, :width, width(doc)), :width)
    reserve = Theme.points(doc.theme, Keyword.get(opts, :keep_with_next, 0))

    unless is_number(reserve) and reserve >= 0,
      do: raise(ArgumentError, "keep_with_next must be nonnegative points")

    if box > width(doc),
      do: Debug.exceeds!(doc, "paragraph does not fit the page", :width, box, width(doc))

    check_height!(doc, style.leading + reserve, "paragraph does not fit the page")

    for key <- [:orphans, :widows] do
      count = Keyword.get(opts, key, 1)

      unless is_integer(count) and count >= 1,
        do: raise(ArgumentError, "#{key} must be a positive integer")
    end

    unless is_boolean(Keyword.get(opts, :keep_together, false)),
      do: raise(ArgumentError, "keep_together must be boolean")

    lines = paragraph_lines(text, box, style, doc)

    # Carry the destination through wrapping and page-break decisions.
    lines =
      case Navigation.entry(text, opts) do
        nil ->
          lines

        entry ->
          lines
          |> Stream.with_index()
          |> Stream.map(fn
            {line, 0} -> {:marked, entry, line}
            {line, _} -> line
          end)
      end

    {lines, style, box, reserve}
  end

  def paragraph(doc, text, opts) do
    {lines, style, box, reserve} = paragraph_layout(doc, text, opts)
    style = Map.put(style, :structure, Tagging.text(doc, Keyword.get(opts, :tag, :p)))
    orphans = Keyword.get(opts, :orphans, 1)
    widows = Keyword.get(opts, :widows, 1)

    cond do
      opts[:keep_together] ->
        lines = Enum.to_list(lines)
        height = length(lines) * style.leading + reserve

        message = "keep_together paragraph must fit on one page"
        if :page_break in lines, do: raise(ArgumentError, message)

        check_height!(doc, height, message)

        draw_lines(ensure_room(doc, height), lines, style, box)

      reserve == 0 and orphans == 1 and widows == 1 ->
        Enum.reduce(lines, doc, fn
          :page_break, page -> new_page(page)
          line, page -> draw_flow_line(ensure_room(page, style.leading), line, style, box)
        end)

      true ->
        rules = %{orphans: orphans, widows: widows, reserve: reserve}

        {page, reversed} =
          Enum.reduce(lines, {doc, []}, fn
            :page_break, {page, acc} ->
              page =
                paginate(page, Enum.reverse(acc), length(acc), style, box, %{rules | reserve: 0})

              {new_page(page), []}

            line, {page, acc} ->
              {page, [line | acc]}
          end)

        paginate(page, Enum.reverse(reversed), length(reversed), style, box, rules)
    end
  end

  defp paginate(doc, lines, count, style, box, rules) do
    check_height!(doc, style.leading + rules.reserve, "paragraph does not fit the page")

    available = remaining(doc) + 1.0e-8
    fits = floor(available / style.leading)
    height = count * style.leading + rules.reserve
    # Leave enough lines for the next page. If the two minima cannot
    # coexist, keep a short paragraph intact or make progress on a full page.
    take = min(fits, count - rules.widows)

    cond do
      height <= available ->
        draw_lines(doc, lines, style, box)

      fits == 0 or count == 1 or (take < rules.orphans and doc.cursor > body_top(doc)) ->
        needed = min(height, rules.orphans * style.leading)
        paginate(Columns.advance(doc, needed), lines, count, style, box, rules)

      true ->
        take = if take < rules.orphans, do: min(fits, max(1, count - 1)), else: take
        {first, rest} = Enum.split(lines, take)
        page = doc |> draw_lines(first, style, box) |> Columns.advance(style.leading)
        paginate(page, rest, count - take, style, box, rules)
    end
  end

  defp draw_lines(doc, lines, style, box),
    do: Enum.reduce(lines, doc, &draw_flow_line(&2, &1, style, box))

  def draw_flow_line(page, {:marked, entry, line}, style, box) do
    draw_flow_line(Navigation.place(page, entry), line, style, box)
  end

  def draw_flow_line(page, line, style, box) do
    page = draw_text_line(page, line, style, page.left, page.cursor + style.size, box)
    %{page | cursor: page.cursor + style.leading}
  end

  def fixed_lines(text, box, style, doc) do
    lines = text |> paragraph_lines(box, style, doc) |> Enum.to_list()
    if :page_break in lines, do: raise(ArgumentError, "form feeds cannot occur inside table text")
    lines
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
    |> InlineText.logical_lines(fn opts, text ->
      opts = Theme.options(doc.theme, opts, [:font, :color | Typography.keys()])

      Enum.reduce(opts, Typography.style(doc, opts, base), fn
        {:font, key}, s -> %{s | key: key, font: Font.lookup!(doc, key)}
        {:color, value}, s -> %{s | color: Theme.ink(doc.theme, value)}
        {:link, target}, s -> %{s | link: Tagging.link(doc, Navigation.target!(target), text)}
        _, s -> s
      end)
    end)
    |> Stream.flat_map(fn {glyphs, ending} ->
      lines = wrap_line(TextLayout.prepare(glyphs, base.direction), max_units, base)

      if ending == :page, do: lines ++ [:page_break], else: lines
    end)
  end

  defp aligned_x(x, _, _, %{align: align}) when align in [:left, :justify], do: x

  defp aligned_x(x, box, glyphs, %{align: :right, size: size}),
    do: x + box - advance(glyphs, size)

  defp aligned_x(x, box, glyphs, %{align: :center, size: size}),
    do: x + (box - advance(glyphs, size)) / 2

  # Separate line references keep wrapped text readable in the structure tree.
  def draw_text_line(doc, line, style, x, baseline, box, opts \\ nil) do
    x = aligned_x(x, box, line, style)

    doc =
      case style do
        %{structure: path} when not is_nil(opts) ->
          draw = &draw_runs(&1, line, style, x, baseline)
          Tagging.mark(doc, path, &Graphics.opacity(&1, opts, draw))

        %{structure: path} when doc.tagged ->
          draw_tagged_line(doc, line, style, x, baseline, path)

        _ ->
          draw_runs(doc, line, style, x, baseline)
      end

    if doc.debug and line != [] do
      Debug.text(doc, x, baseline - style.size, advance(line, style.size), style.leading, box)
    else
      doc
    end
  end

  defp runs(line) do
    line
    |> TextLayout.expand()
    |> Enum.chunk_by(fn {_, {style, _, _}, _} -> style end)
  end

  # Split the marked content only at link boundaries. Keep the same run
  # advances and rectangles as untagged text, even with multiple fonts.
  defp draw_tagged_line(doc, line, style, x, baseline, path) do
    groups = Enum.chunk_by(runs(line), &run_link/1)

    case groups do
      [] ->
        Tagging.mark(doc, path, & &1)

      _ ->
        draw_groups(doc, groups, style, x, baseline, path)
    end
  end

  defp run_link([{_, {style, _, _}, _} | _]), do: style.link

  defp draw_groups(doc, [group | rest], style, x, baseline, path) do
    owner = Tagging.link_path(run_link(hd(group)), path)
    page = Tagging.mark(doc, owner, &paint_runs(&1, group, style, x, baseline, owner))

    if rest == [] do
      page
    else
      right = Enum.reduce(group, x, &(&2 + advance(&1, style.size)))
      draw_groups(page, rest, style, right, baseline, path)
    end
  end

  defp draw_runs(doc, line, style, x, baseline),
    do: paint_runs(doc, runs(line), style, x, baseline, nil)

  defp paint_runs(doc, runs, style, x, baseline, path) do
    {doc, _} =
      Enum.reduce(runs, {doc, x}, fn [{_, {run_style, _, _}, _} | _] = run, {page, x} ->
        right = x + advance(run, style.size)
        page = draw_run(page, run, run_style, x, baseline, right)

        page =
          if run_style.link && right > x do
            top = page.height - baseline + style.size
            Navigation.link(page, run_style.link, [x, top - style.leading, right, top], path)
          else
            page
          end

        {page, right}
      end)

    doc
  end

  def ensure_room(doc, height) do
    page = if remaining(doc) + 1.0e-8 < height, do: Columns.advance(doc, height), else: doc

    if remaining(page) + 1.0e-8 < height,
      do: Debug.exceeds!(page, "content exceeds the page body", :height, height, remaining(page))

    page
  end

  def flow_block(doc, height, draw) do
    positive!(height, :height)

    check_height!(doc, height, "block is taller than the content area", 0)

    page = ensure_room(doc, height)
    drawn = draw_positioned(page, page.cursor, draw, "flow block", :page)

    drawn =
      if page.debug,
        do: Debug.box(drawn, :region, page.left, page.cursor, width(page), height),
        else: drawn

    %{drawn | cursor: page.cursor + height}
  end

  def draw_positioned(page, y, draw, name, scope \\ :graphics) do
    # Reject page breaks before they can flush a streaming document.
    token = {:positioned, name, make_ref()}
    drawn = draw.(%{page | group: token}, page.left, y)

    unless is_struct(drawn, Scribex) and drawn.group == token and drawn.cursor == page.cursor and
             drawn.finished === page.finished and drawn.output === page.output and
             drawn.marks === page.marks,
           do: raise(ArgumentError, "#{name} must return the page with only positioned drawing")

    # Annotations live on the page, outside graphics transforms and XObjects.
    # Check the result here so nested layout callbacks cannot bypass the scope.
    if scope == :graphics and
         (drawn.links !== page.links or drawn.attachments !== page.attachments),
       do: raise(ArgumentError, "cannot add annotations or attachments inside #{name}")

    %{drawn | group: page.group}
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

  def ellipse_path(doc, x, y, rx, ry) do
    path(doc, ellipse_commands(x, y, rx, ry, :top))
  end

  def ellipse_commands(x, y, rx, ry, start) do
    kx = rx * @quarter_circle
    ky = ry * @quarter_circle
    top_right = {:curve_to, x + kx, y - ry, x + rx, y - ky, x + rx, y}

    rest = [
      {:curve_to, x + rx, y + ky, x + kx, y + ry, x, y + ry},
      {:curve_to, x - kx, y + ry, x - rx, y + ky, x - rx, y},
      {:curve_to, x - rx, y - ky, x - kx, y - ry, x, y - ry}
    ]

    case start do
      :top -> [{:move_to, x, y - ry}, top_right | rest] ++ [:close]
      :right -> [{:move_to, x + rx, y} | rest] ++ [top_right, :close]
    end
  end

  def rounded_rect_path(doc, x, y, width, height, radius) do
    path(doc, rounded_rect_commands(x, y, width, height, radius))
  end

  def rounded_rect_commands(x, y, width, height, radius) do
    right = x + width
    bottom = y + height
    inset = radius * (1 - @quarter_circle)

    [
      {:move_to, x + radius, y},
      {:line_to, right - radius, y},
      {:curve_to, right - inset, y, right, y + inset, right, y + radius},
      {:line_to, right, bottom - radius},
      {:curve_to, right, bottom - inset, right - inset, bottom, right - radius, bottom},
      {:line_to, x + radius, bottom},
      {:curve_to, x + inset, bottom, x, bottom - inset, x, bottom - radius},
      {:line_to, x, y + radius},
      {:curve_to, x, y + inset, x + inset, y, x + radius, y},
      :close
    ]
  end

  defp cubic(doc, control1, control2, endpoint),
    do: [point(doc, control1), point(doc, control2), point(doc, endpoint), "c "]

  def polygon_path(doc, [first, second, third | rest]) when is_list(rest) do
    edges = Enum.map([second, third | rest], fn vertex -> [point(doc, vertex), "l "] end)
    [point(doc, first), "m ", edges, "h "]
  end

  def polygon_path(_, _), do: raise(ArgumentError, "polygon needs at least three {x, y} points")

  # length/1 in the guard rejects improper lists before Enum.map/2.
  # credo:disable-for-next-line Credo.Check.Warning.ExpensiveEmptyEnumCheck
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

  def paint(doc, path, {:shading, tag}, stroke, weight, dash) do
    # Restore the original clip before stroking the outline at full width.
    shaded = paint_op(doc, ["q ", path, "W n /", tag, " sh Q\n"])

    if stroke do
      paint(shaded, path, nil, stroke, weight, dash)
    else
      dash_pattern(dash)
      shaded
    end
  end

  def paint(doc, path, fill, stroke, weight, dash) do
    paint_solid(doc, path, fill, stroke, weight, dash_pattern(dash), %{evenodd: false})
  end

  def paint_solid(doc, path, fill, stroke, weight, dash_command, style) do
    operator =
      cond do
        fill && stroke && style.evenodd -> "B*"
        fill && stroke -> "B"
        fill && style.evenodd -> "f*"
        fill -> "f"
        true -> "S"
      end

    paint_op(doc, [
      "q ",
      if(fill, do: [fill, " rg "], else: []),
      if(stroke, do: [stroke, " RG "], else: []),
      stroke_style(weight, dash_command, if(stroke, do: style)),
      path,
      operator,
      " Q\n"
    ])
  end

  def stroke_style(weight, dash_command, style) do
    caps =
      case style do
        %{cap: cap, join: join} -> [number(cap), " J ", number(join), " j 4 M "]
        _ -> []
      end

    [number(weight), " w ", dash_command, caps]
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
