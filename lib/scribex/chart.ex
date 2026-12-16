defmodule Scribex.Chart do
  @moduledoc false
  alias Scribex, as: PDF
  alias Scribex.{Layout, Theme}

  @palette ~w(#14665F #E06837 #4767AC #D6A535 #8A5284 #69A894)
  @round_types [:pie, :donut]

  def draw(doc, x, y, type, data, opts) do
    unless type in [:bar, :line, :area, :pie, :donut],
      do: raise(ArgumentError, "chart type must be :bar, :line, :area, :pie or :donut")

    unless is_number(x) and is_number(y) and abs(x) <= 1.0e9 and abs(y) <= 1.0e9,
      do: raise(ArgumentError, "chart coordinates must be numbers within +/-1 billion points")

    config = options!(doc, type, opts)
    {categories, series} = data!(type, data, Map.fetch(config, :categories))
    items = Enum.zip(series, Stream.cycle(config.colors))
    box = {x, y, config.width, config.height}

    PDF.clip(doc, {:rect, x, y, config.width, config.height}, fn page ->
      {page, box} = legend(page, box, items, config)

      if type in @round_types,
        do: slices(page, box, type, items, config),
        else: plot(page, box, type, categories, items, config)
    end)
  end

  defp options!(doc, type, opts) do
    unless Keyword.keyword?(opts),
      do: raise(ArgumentError, "chart options must be a keyword list")

    round? = type in @round_types
    keys = if round?, do: [], else: [:categories, axes: true, grid_color: "#CCD6DA"]
    named? = Keyword.has_key?(opts, :categories)

    options =
      Keyword.validate!(
        opts,
        keys ++
          [
            :width,
            :height,
            style: :caption,
            colors: @palette,
            labels: true,
            legend: round? or named?
          ]
      )
      |> Map.new()

    for key <- [:width, :height] do
      n = options[key]

      unless is_number(n) and n > 0 and n <= 1.0e9,
        do: raise(ArgumentError, "chart #{key} must be positive and at most 1 billion points")
    end

    for key <- [:axes, :labels, :legend], Map.has_key?(options, key) do
      unless is_boolean(options[key]), do: raise(ArgumentError, "chart #{key} must be boolean")
    end

    if options.legend and not (round? or named?),
      do: raise(ArgumentError, "a series legend requires named series and :categories")

    if not round?, do: Theme.ink(doc.theme, options.grid_color)
    colors = options.colors
    bounded_list!(colors, 32, "colors")
    Enum.each(colors, &Theme.ink(doc.theme, &1))
    style = Layout.style(doc, Theme.options(doc.theme, style: options.style))
    %{options | style: style}
  end

  defp data!(type, data, :error) do
    bounded_list!(data, if(type in @round_types, do: 32, else: 1024), "data")

    Enum.each(data, fn
      {name, value} ->
        label!(name)
        value!(value)

        if type in @round_types and value < 0,
          do: raise(ArgumentError, "pie and donut values must be nonnegative")

      _ ->
        raise ArgumentError, "expected {label, value} chart data"
    end)

    if type in @round_types do
      unless Enum.any?(data, fn {_, value} -> value > 0 end),
        do: raise(ArgumentError, "pie and donut charts need a positive total")

      {[], data}
    else
      {categories, values} = Enum.unzip(data)
      {categories, [{nil, values}]}
    end
  end

  defp data!(_, data, {:ok, categories}) do
    bounded_list!(categories, 1024, "categories")
    Enum.each(categories, &label!/1)
    bounded_list!(data, 12, "series")
    count = length(categories)

    Enum.each(data, fn
      {name, values} when is_list(values) and length(values) == count ->
        label!(name)
        Enum.each(values, &value!/1)

      _ ->
        raise ArgumentError, "expected {series_name, values} with one value per category"
    end)

    {categories, data}
  end

  defp bounded_list!(list, limit, _) when is_list(list) and length(list) in 1..limit//1, do: :ok

  defp bounded_list!(_, limit, name),
    do: raise(ArgumentError, "chart #{name} must be a list of 1 to #{limit} entries")

  defp label!(text) do
    unless is_binary(text) and byte_size(text) in 1..128 and String.valid?(text) and
             not String.contains?(text, ["\n", "\r", "\f"]),
           do:
             raise(
               ArgumentError,
               "chart labels must be single-line UTF-8 strings of 1 to 128 bytes"
             )
  end

  defp value!(n) when is_number(n) and (n == 0 or (abs(n) >= 1.0e-12 and abs(n) <= 1.0e12)),
    do: :ok

  defp value!(_),
    do: raise(ArgumentError, "expected zero or a chart number with magnitude 1e-12 to 1e12")

  defp measure(text, style), do: Layout.advance(Layout.single_line(text, style), style.size)

  defp label(doc, x, y, text, style, align) do
    Layout.draw_text_line(doc, Layout.single_line(text, style), %{style | align: align}, x, y, 0)
  end

  defp legend(doc, box, _, %{legend: false}), do: {doc, box}

  defp legend(doc, {x, y, w, h}, items, %{style: style}) do
    size = style.size
    row = 1.6 * size

    {doc, _, top} =
      Enum.reduce(items, {doc, x, y}, fn {{name, _}, color}, {page, left, top} ->
        width = measure(name, style) + 1.4 * size
        if width > w, do: raise(ArgumentError, "chart legend entry exceeds chart width")
        {left, top} = if left + width > x + w, do: {x, top + row}, else: {left, top}

        page =
          page
          |> PDF.rect(left, top + 0.2 * size, size * 0.8, size * 0.8, fill: color)
          |> label(left + 1.4 * size, top + size, name, style, :left)

        {page, left + width + 1.6 * size, top}
      end)

    used = top - y + row + size * 0.5
    {doc, {x, y + used, w, h - used}}
  end

  defp fit!(w, h) when w >= 6 and h >= 6, do: :ok
  defp fit!(_, _), do: raise(ArgumentError, "chart too small for plot, labels or legend")

  defp plot(doc, {x, y, w, h}, type, categories, items, opts) do
    style = opts.style
    size = style.size
    count = length(categories)
    pad = if opts.axes, do: max(3, size * 0.65), else: 3
    height = h - 2 * pad - if(opts.labels, do: 1.6 * size, else: 0)
    top = y + pad
    values = Enum.flat_map(items, fn {{_, values}, _} -> values end)
    {low, high, ticks} = scale(values, opts.axes, height, size)
    project = fn value -> top + (high - value) / (high - low) * height end
    zero = project.(0)
    axis = if opts.axes, do: max_width(ticks, style) + size, else: 0
    widest = if opts.labels, do: max_width(categories, style), else: 0
    # Leave space for the first and last centered labels outside their slots.
    width = w - axis
    inset = if count > 1, do: max(0, (widest * count - width) / (2 * (count - 1))), else: 0
    fit!(width - 2 * inset, height)
    if widest > width, do: raise(ArgumentError, "category label exceeds chart width")
    step = (width - 2 * inset) / count
    left = x + axis + inset
    center = fn index -> left + (index + 0.5) * step end

    doc =
      Enum.reduce(ticks, doc, fn {value, text}, page ->
        at = project.(value)

        page
        |> PDF.line(left, at, left + step * count, at,
          color: opts.grid_color,
          width: if(value == 0, do: 1.2, else: 0.5)
        )
        |> label(left - size * 0.65, at + size * 0.33, text, style, :right)
      end)

    doc =
      if opts.labels do
        stride = max(1, ceil((widest + 4) / step))

        categories
        |> Enum.with_index()
        |> Enum.take_every(stride)
        |> Enum.reduce(doc, fn {text, i}, page ->
          label(page, center.(i), y + h - size * 0.35, text, style, :center)
        end)
      else
        doc
      end

    bands = length(items)

    items
    |> Enum.with_index()
    |> Enum.reduce(doc, fn {{{_, values}, color}, index}, page ->
      points = Enum.with_index(values, fn value, i -> {center.(i), project.(value)} end)

      case type do
        :bar -> bars(page, points, zero, color, index, step * 0.72 / bands, bands)
        _ -> line(page, points, zero, color, type)
      end
    end)
  end

  defp max_width(entries, style) do
    Enum.reduce(entries, 0, fn
      {_, text}, acc -> max(acc, measure(text, style))
      text, acc -> max(acc, measure(text, style))
    end)
  end

  # Use integer tick indices so zero is exact even across mixed-sign data.
  defp scale(values, axes, height, size) do
    {lo, hi} = Enum.min_max([0 | values])
    hi = if lo == hi, do: 1, else: hi

    if axes do
      if height < 3 * size, do: raise(ArgumentError, "chart too short for axis labels")
      intervals = min(5, floor(height / (1.5 * size)))
      raw = (hi - lo) / intervals
      exponent = floor(:math.log10(raw))
      power = :math.pow(10, exponent)
      step = Enum.find([1, 2, 5], 10, &(&1 * power >= raw)) * power
      first = floor(lo / step)
      last = ceil(hi / step)
      ticks = for i <- first..last, do: {i * step, tick(i * step, exponent)}
      {first * step, last * step, ticks}
    else
      {lo, hi, []}
    end
  end

  defp tick(n, _) when n == trunc(n), do: Integer.to_string(trunc(n))
  defp tick(n, exponent), do: :erlang.float_to_binary(n, [:compact, decimals: -exponent])

  defp bars(doc, points, zero, color, index, width, bands) do
    Enum.reduce(points, doc, fn {x, y}, page ->
      left = x + (index - bands / 2 + 0.05) * width

      if y == zero,
        do: page,
        else: PDF.rect(page, left, min(y, zero), width * 0.9, abs(y - zero), fill: color)
    end)
  end

  defp line(doc, [{x, y}], _, color, _), do: PDF.circle(doc, x, y, 2.5, fill: color)

  defp line(doc, [{x, y} | rest] = points, zero, color, type) do
    path = [{:move_to, x, y} | Enum.map(rest, fn {px, py} -> {:line_to, px, py} end)]

    doc =
      if type == :area do
        {end_x, _} = List.last(rest)

        PDF.path(doc, path ++ [{:line_to, end_x, zero}, {:line_to, x, zero}, :close],
          fill: color,
          fill_opacity: 0.22
        )
      else
        doc
      end

    doc = PDF.path(doc, path, stroke: color, line_width: 1.8)

    if length(points) <= 24 do
      Enum.reduce(points, doc, fn {px, py}, page -> PDF.circle(page, px, py, 2.5, fill: color) end)
    else
      doc
    end
  end

  defp slices(doc, {x, y, w, h}, type, items, opts) do
    fit!(w, h)
    radius = min(w, h) / 2
    inner = if type == :pie, do: 0, else: radius * 0.55
    center = {x + w / 2, y + h / 2}
    total = Enum.sum(for {{_, n}, _} <- items, do: n)

    {doc, _} =
      Enum.reduce(items, {doc, -:math.pi() / 2}, fn {{_, n}, color}, {page, start} ->
        sweep = 2 * :math.pi() * (n / total)
        stop = start + sweep

        if n == 0 do
          {page, start}
        else
          outer = arc(center, radius, start, sweep, :move_to)
          # Reverse the inner arc to leave a transparent hole on any background.
          back =
            if inner == 0,
              do: [{:line_to, elem(center, 0), elem(center, 1)}],
              else: arc(center, inner, stop, -sweep, :line_to)

          page = PDF.path(page, outer ++ back ++ [:close], fill: color)
          page = percentage(page, center, radius, inner, start, sweep, color, opts)
          {page, stop}
        end
      end)

    doc
  end

  # Cubic Bézier approximations of circular arcs, at most 90 degrees each.
  defp arc({cx, cy}, r, start, sweep, command) do
    count = max(1, ceil(abs(sweep) / (:math.pi() / 2)))
    angle = sweep / count
    k = 4 / 3 * :math.tan(angle / 4)

    curves =
      for i <- 1..count do
        a = start + (i - 1) * angle
        b = start + i * angle

        {:curve_to, cx + r * (:math.cos(a) - k * :math.sin(a)),
         cy + r * (:math.sin(a) + k * :math.cos(a)), cx + r * (:math.cos(b) + k * :math.sin(b)),
         cy + r * (:math.sin(b) - k * :math.cos(b)), cx + r * :math.cos(b), cy + r * :math.sin(b)}
      end

    [{command, cx + r * :math.cos(start), cy + r * :math.sin(start)} | curves]
  end

  defp percentage(doc, _, _, _, _, _, _, %{labels: false}), do: doc

  defp percentage(doc, {cx, cy}, radius, inner, start, sweep, color, %{style: style}) do
    text = "#{round(sweep * 50 / :math.pi())}%"
    distance = max(radius * 0.6, (radius + inner) / 2)
    angle = start + sweep / 2
    room = min(radius - distance, distance * :math.sin(min(:math.pi(), sweep) / 2))
    width = measure(text, style)

    if :math.sqrt(width * width + style.size * style.size) / 2 + 1 <= room do
      x = cx + distance * :math.cos(angle)
      y = cy + distance * :math.sin(angle)

      label(
        doc,
        x,
        y + style.size * 0.33,
        text,
        %{style | color: contrast(Theme.color(doc.theme, color))},
        :center
      )
    else
      doc
    end
  end

  defp contrast("#" <> hex) do
    <<r, g, b>> = Base.decode16!(hex, case: :mixed)
    contrast({r, g, b})
  end

  defp contrast({r, g, b}) do
    if 299 * r + 587 * g + 114 * b >= 134_000, do: "0 0 0", else: "1 1 1"
  end
end
