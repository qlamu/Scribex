defmodule Scribex.Typography do
  @moduledoc false
  alias Scribex.{Font, Kerning, Layout, TrueType}

  @keys [:fallback, :kerning, :character_spacing, :script, :underline, :strikethrough]
  def keys, do: @keys

  def style(doc, opts, base) do
    opts
    |> Keyword.take(@keys)
    |> Enum.reduce(base, fn
      {:fallback, keys}, s when is_list(keys) ->
        %{s | fallback: Enum.map(keys, &{&1, Font.lookup!(doc, &1)})}

      {:character_spacing, points}, s when is_number(points) ->
        %{s | spacing: points * 1000 / s.size}

      {:script, :normal}, s ->
        %{s | scale: 1, shift: 0}

      {:script, :superscript}, s ->
        %{s | scale: 0.7, shift: -0.3}

      {:script, :subscript}, s ->
        %{s | scale: 0.7, shift: 0.18}

      {key, value}, s when key in [:kerning, :underline, :strikethrough] and is_boolean(value) ->
        Map.put(s, key, value)

      {key, _}, _ ->
        raise ArgumentError, "invalid #{key} option"
    end)
  end

  # The most recent glyph has no trailing adjustment until its neighbour fits.
  # A saved break therefore never includes spacing across the line boundary.
  def adjust([], _), do: {[], 0}

  def adjust([{_, {%{kerning: false, spacing: n}, _, _}, _} | _] = rev, _) when n == 0,
    do: {rev, 0}

  def adjust([{a, {s, left, _} = data, w} | rest], {b, {other, right, _}, _}) do
    kern =
      cond do
        not s.kerning or not other.kerning or s.key != other.key or s.shift != other.shift -> 0
        is_map(s.font) -> TrueType.kern(s.font, left, right)
        true -> Kerning.pair(s.font, a, b)
      end

    delta = s.spacing + kern * s.scale
    {[{a, data, w + delta} | rest], delta}
  end

  def justify([last], _), do: [last]

  def justify([line | rest], limit) do
    {leading, body} = Enum.split_while(line, &space?/1)
    {trailing, words} = body |> Enum.reverse() |> Enum.split_while(&space?/1)
    count = Enum.count(words, &space?/1)

    line =
      if count > 0 do
        extra = (limit - Layout.advance(line, 1000)) / count

        leading ++
          Enum.reduce(words, Enum.reverse(trailing), fn
            {32, data, w}, acc -> [{32, data, w + extra} | acc]
            glyph, acc -> [glyph | acc]
          end)
      else
        line
      end

    [line | justify(rest, limit)]
  end

  defp space?({cp, _, _}), do: cp == 32

  # TJ offsets are subtracted in thousandths of the current run's font size.
  # Between runs the next absolute text origin already includes the adjustment.
  # Split only at marks that need moving. Ts is in points, TJ in
  # thousandths of the scaled font size. Restore both axes after the mark.
  def show(bytes, glyphs, %{font: %{opentype: _}} = style) do
    {parts, _} =
      glyphs
      |> Enum.chunk_by(&positioned?/1)
      |> Enum.map_reduce(bytes, fn [head | _] = run, bytes ->
        n = length(run) * 2
        <<part::binary-size(^n), rest::binary>> = bytes

        if positioned?(head) do
          {marks, _} = Enum.map_reduce(run, part, &mark(&1, &2, style))
          {marks, rest}
        else
          # Include any adjustment on the last glyph before the next run.
          {_, {_, _, natural}, advance} = List.last(run)
          delta = natural - advance / style.scale
          extra = if delta == 0, do: [], else: ["[", offset(nil, delta), "] TJ "]
          {[chunks(part, run, style.scale, 2, 0, []), " ", extra], rest}
        end
      end)

    parts
  end

  def show(bytes, glyphs, style) do
    stride = if is_map(style.font), do: 2, else: 1
    chunks(bytes, glyphs, style.scale, stride, 0, [])
  end

  defp positioned?({{:ot, _, _, x, y}, _, _}), do: x != 0 or y != 0
  defp positioned?(_), do: false

  defp mark(
         {{:ot, _, _, x, y}, {_, _, natural}, advance},
         <<cid::binary-size(2), rest::binary>>,
         style
       ) do
    rise = y * style.size * style.scale / 1000
    correction = x + natural - advance / style.scale

    part = [
      Layout.number(rise),
      " Ts [",
      offset(nil, -x),
      " <",
      Base.encode16(cid),
      "> ",
      offset(nil, correction),
      "] TJ 0 Ts "
    ]

    {part, rest}
  end

  defp chunks(bytes, [_], _, _, _, []), do: ["<", Base.encode16(bytes), "> Tj"]

  defp chunks(bytes, [_], _, _, _, acc),
    do: ["[", Enum.reverse(acc), "<", Base.encode16(bytes), ">] TJ"]

  defp chunks(bytes, [{cp, {_, _, natural}, advance} | tail], scale, stride, n, acc) do
    n = n + stride

    if natural * scale == advance do
      chunks(bytes, tail, scale, stride, n, acc)
    else
      <<part::binary-size(^n), rest::binary>> = bytes
      item = ["<", Base.encode16(part), "> ", offset(cp, natural - advance / scale), " "]
      chunks(rest, tail, scale, stride, 0, [item | acc])
    end
  end

  # Some readers infer word boundaries from individual TJ numbers, even for
  # negative kerning. Consecutive numbers add up to the same displacement.
  defp offset(cp, value) when cp != 32 and abs(value) > 80 do
    steps = min(16, ceil(abs(value) / 80))
    step = trunc(value / steps)

    [
      List.duplicate([Layout.number(step), " "], steps - 1),
      Layout.number(value - (steps - 1) * step)
    ]
  end

  defp offset(_, value), do: Layout.number(value)
end
