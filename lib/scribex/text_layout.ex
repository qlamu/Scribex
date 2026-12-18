defmodule Scribex.TextLayout do
  @moduledoc false
  alias Scribex.{Bidi, Font, Shaping, Typography}

  # WinAnsi cannot represent multi-scalar graphemes. Keep the lightweight
  # scalar path for ordinary reports with no registered faces in use.
  def prepare(text, :logical, %{font: font, fallback: []} = style) when is_atom(font),
    do: {nil, Font.glyphs(text, style)}

  def prepare(text, direction, style) do
    text |> String.graphemes() |> Enum.map(&{&1, style}) |> prepare(direction)
  end

  # Each unit has a break code, an embedding level and a list of glyphs
  # in painting order. Never split a grapheme or a cursive connection.
  def prepare(items, :logical), do: {nil, Enum.map(items, &unit({&1, 0}))}

  def prepare(items, direction) do
    {base, resolved} = Bidi.resolve(items, direction)
    {base, shape(resolved, [])}
  end

  defp unit({{<<cp::utf8, rest::binary>>, style}, level}) do
    displayed = Bidi.mirror(cp, level)
    glyphs = Font.cluster([displayed | String.to_charlist(rest)], style)
    {cp, {level, glyphs}, width(glyphs)}
  end

  defp width(glyphs), do: Enum.reduce(glyphs, 0, fn {_, _, w}, sum -> sum + w end)
  def minimum({_, {_, glyphs}, _}), do: width(glyphs)
  def minimum({_, {style, _, w}, _}), do: w * style.scale

  # Unicode Arabic Presentation Forms-B lists the isolated, final, initial
  # and medial forms in order. Derive their logical strings from the VM's
  # Unicode compatibility decompositions, including the lam-alef pairs.
  @forms 0xFE80..0xFEFC
         |> Enum.group_by(fn cp -> String.normalize(<<cp::utf8>>, :nfkc) end)
         |> Map.put("ـ", List.duplicate(0x640, 4))

  defp shape([], acc), do: Enum.reverse(acc)

  defp shape([{{<<cp::utf8, _::binary>>, _}, 1} | _] = items, acc)
       when cp in 0x621..0x63A or cp in 0x640..0x64A do
    {letters, tail} = connected(items, [])
    last = length(letters) - 1

    glyphs =
      letters
      |> Enum.with_index()
      |> Enum.flat_map(fn {{text, marks, style}, i} ->
        # Letters are already in visual order (leftmost logical end first).
        index = if(i < last, do: 1, else: 0) + if(i > 0, do: 2, else: 0)
        Shaping.arabic(text, marks, index, style) || basic_arabic(text, marks, index, style)
      end)

    shape(tail, [{cp, {1, glyphs}, width(glyphs)} | acc])
  end

  defp shape([{{<<cp::utf8, _::binary>> = text, style}, level} = item | tail], acc)
       when cp in 0x904..0x939 do
    case Shaping.devanagari(text, style, level, tail) do
      nil -> shape(tail, [unit(item) | acc])
      {glyphs, rest} -> shape(rest, [{cp, {level, glyphs}, width(glyphs)} | acc])
    end
  end

  defp shape([{{<<cp::utf8>>, _}, _} | tail], acc) when cp in [0x200E, 0x200F, 0x61C],
    do: shape(tail, acc)

  defp shape([item | tail], acc), do: shape(tail, [unit(item) | acc])

  defp basic_arabic(text, {left, right}, index, style) do
    form = Enum.at(Map.fetch!(@forms, text), index)

    key =
      case text do
        <<base::utf8>> when index == 0 or base == 0x640 -> base
        _ -> {form, text}
      end

    Font.cluster([key | String.to_charlist(left <> right)], style)
  end

  defp connected(
         [{{<<"ل", marks::binary>>, style}, 1}, {{<<a::utf8, rest::binary>>, _}, 1} | tail],
         acc
       )
       when a in [0x622, 0x623, 0x625, 0x627],
       do: {[{<<"ل", a::utf8>>, {marks, rest}, style} | acc], tail}

  defp connected([{{<<cp::utf8, marks::binary>>, style}, 1} | tail], acc) do
    text = <<cp::utf8>>
    acc = [{text, {marks, ""}, style} | acc]

    case tail do
      [{{<<next::utf8, _::binary>>, _}, 1} | _]
      when next in 0x622..0x63A or next in 0x640..0x64A ->
        if length(Map.fetch!(@forms, text)) == 4, do: connected(tail, acc), else: {acc, tail}

      _ ->
        {acc, tail}
    end
  end

  # Save the adjustment on the previous logical unit while measuring.
  # Within RTL text the pair is painted in the opposite order.
  def adjust([{cp, {level, left} = data, w} | tail] = rev, {_, {next, right}, _}) do
    {_, delta} =
      cond do
        level == 1 and next == 1 ->
          Typography.adjust([List.last(right)], hd(left))

        level == next ->
          Typography.adjust([List.last(left)], hd(right))

        true ->
          {_, {style, _, _}, _} = List.last(left)
          {nil, style.spacing}
      end

    if delta == 0, do: {rev, 0}, else: {[{cp, data, w + delta} | tail], delta}
  end

  def adjust(rev, glyph), do: Typography.adjust(rev, glyph)

  def visual(line, nil), do: line

  def visual(line, base) do
    # Carry tracking across a change of direction as a gap at the outer
    # level. Moving it with a letter can leave a space at the line end.
    line
    |> gaps()
    |> Bidi.reorder(base)
    |> Enum.reduce([], fn
      {:gap, _, delta}, [{cp, data, w} | tail] -> [{cp, data, w + delta} | tail]
      item, acc -> [item | acc]
    end)
    |> Enum.reverse()
  end

  defp gaps([{cp, {level, glyphs} = data, w} = unit, {_, {next, _}, _} | _] = [_ | rest]) do
    natural = width(glyphs)

    if w == natural do
      [unit | gaps(rest)]
    else
      [{cp, data, natural}, {:gap, {min(level, next), []}, w - natural} | gaps(rest)]
    end
  end

  defp gaps(line), do: line

  def expand([{_, {_, _}, _} | _] = units) do
    Enum.flat_map(units, fn {_, {_, glyphs}, w} ->
      delta = w - width(glyphs)

      if delta == 0 do
        glyphs
      else
        List.update_at(glyphs, -1, fn {cp, data, advance} -> {cp, data, advance + delta} end)
      end
    end)
  end

  def expand(line), do: line
end
