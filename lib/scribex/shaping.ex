defmodule Scribex.Shaping do
  @moduledoc false
  alias Scribex.{Font, TrueType}
  alias Scribex.TrueType.OpenType

  @forms {"isol", "fina", "init", "medi"}

  # TextLayout has already determined joining context, including which
  # lam-alef pairs belong together. Select forms before required ligatures.
  def arabic(text, {left, right}, index, style) do
    bases = String.to_charlist(text)
    codes = String.to_charlist(text <> left <> right)

    if selection = Font.shaping_face(style, codes, "arab") do
      if length(codes) > 32, do: raise(ArgumentError, "Arabic cluster exceeds 32 characters")
      {style, plan} = selection
      ids = ids(bases, style)

      shaped =
        case ids do
          [base] ->
            OpenType.substitute([base], plan, [elem(@forms, index)])

          [lam, alef] ->
            first = OpenType.substitute([lam], plan, [elem(@forms, index + 2)])
            last = OpenType.substitute([alef], plan, ["fina"])
            OpenType.substitute(first ++ last, plan, ["rlig"])
        end

      case shaped do
        [gid] ->
          source =
            case bases do
              [cp] -> <<cp::utf8>> <> left
              [lam, alef] -> <<lam::utf8>> <> left <> <<alef::utf8>> <> right
            end

          positions =
            arabic_marks(left, gid, 0, style, plan) ++ arabic_marks(right, gid, 1, style, plan)

          glyphs([{gid, 0, 0} | positions], source, style) |> Enum.reverse()

        [lam, alef] ->
          arabic_letter(alef, List.last(bases), right, style, plan) ++
            arabic_letter(lam, hd(bases), left, style, plan)
      end
    end
  end

  defp arabic_letter(gid, cp, marks, style, plan) do
    positions = arabic_marks(marks, gid, 0, style, plan)
    glyphs([{gid, 0, 0} | positions], <<cp::utf8>> <> marks, style) |> Enum.reverse()
  end

  defp arabic_marks("", _, _, _, _), do: []

  defp arabic_marks(text, gid, component, style, plan) do
    # Shadda sits closer to the base than vowels even in normalized text.
    # Start a new stack for each component of a lam-alef ligature.
    text
    |> String.to_charlist()
    |> Enum.sort_by(&(&1 != 0x651))
    |> ids(style)
    |> OpenType.substitute(plan, ["ccmp"])
    |> Enum.scan(nil, fn mark, prev ->
      {x, y} =
        stack(plan, prev, mark) ||
          OpenType.attachment(plan, "mark", gid, mark, component) || {0, 0}

      {mark, x, y}
    end)
  end

  defp stack(_, nil, _), do: nil

  defp stack(plan, {prev, x, y}, mark) do
    case OpenType.attachment(plan, "mkmk", prev, mark) do
      nil -> nil
      {dx, dy} -> {x + dx, y + dy}
    end
  end

  # Join consonant + virama + consonant across grapheme boundaries too.
  # The Unicode data used by older supported Elixir versions breaks here.
  def devanagari(text, style, level, tail) do
    if Font.shaping_face(style, String.to_charlist(text), "dev2") do
      {source, rest} = syllable(text, style, level, tail)
      codes = String.to_charlist(source)
      if length(codes) > 32, do: raise(ArgumentError, "Devanagari syllable exceeds 32 characters")

      if selection = Font.shaping_face(style, codes, "dev2") do
        {style, plan} = selection
        {reph, body} = reph(codes, style, plan)
        {pre, body} = Enum.split_with(body, &(&1 == 0x93F))
        body = ids(body, style) |> OpenType.substitute(plan, ~w(nukt akhn rkrf))

        body =
          if List.last(codes) == 0x94D, do: body, else: OpenType.substitute(body, plan, ~w(half))

        body = OpenType.substitute(body, plan, ~w(cjct))

        result =
          (ids(pre, style) ++ body ++ reph)
          |> OpenType.substitute(plan, ~w(pres abvs blws psts))

        painted = glyphs(indic_positions(result, style, plan), source, style)
        {distances(painted, plan), rest}
      end
    end
  end

  defp syllable(
         text,
         style,
         level,
         [{{<<c::utf8, _::binary>> = next, style}, level} | rest] = tail
       )
       when c in 0x915..0x939 do
    if String.ends_with?(text, "्") do
      if byte_size(text) + byte_size(next) > 96,
        do: raise(ArgumentError, "Devanagari syllable exceeds 32 characters")

      syllable(text <> next, style, level, rest)
    else
      {text, tail}
    end
  end

  defp syllable(text, _, _, tail), do: {text, tail}

  defp reph([0x930, 0x94D, c | rest] = codes, style, plan) when c in 0x915..0x939 do
    case OpenType.substitute(ids([0x930, 0x94D], style), plan, ["rphf"]) do
      [gid] -> {[gid], [c | rest]}
      _ -> {[], codes}
    end
  end

  defp reph(codes, _, _), do: {[], codes}

  defp indic_positions(ids, style, plan) do
    Enum.scan(ids, nil, fn
      id, nil ->
        {id, 0, 0}

      id, {prev, _, _} ->
        offset =
          OpenType.attachment(plan, "abvm", prev, id) ||
            OpenType.attachment(plan, "blwm", prev, id) ||
            OpenType.attachment(plan, "mark", prev, id)

        case offset do
          nil -> {id, 0, 0}
          {x, y} -> {id, x - TrueType.width(style.font, prev) * style.font.units / 1000, y}
        end
    end)
  end

  defp distances([{cp, {style, left, _} = data, w}, {_, {_, right, _}, _} | _] = [_ | rest], plan) do
    delta = OpenType.distance(plan, left, right) * 1000 / style.font.units
    [{cp, data, w + delta * style.scale} | distances(rest, plan)]
  end

  defp distances(last, _), do: last

  defp ids(codes, style) do
    Enum.map(codes, fn cp ->
      {id, _} = TrueType.glyph(style.font, cp)
      id
    end)
  end

  # CIDs identify both the chosen outline and its logical Unicode slice.
  # Keep the slices in source order across reordered and collapsed glyphs.
  defp glyphs(positions, source, style) do
    n = length(positions)
    codes = String.codepoints(source)
    {prefix, suffix} = Enum.split(codes, length(codes) - n + 1)
    factor = 1000 / style.font.units

    Enum.zip_with(positions, [IO.iodata_to_binary(prefix) | suffix], fn {gid, x, y}, text ->
      w = TrueType.width(style.font, gid)
      key = {:ot, gid, text, x * factor, y * factor}
      {key, {style, gid, w}, w * style.scale}
    end)
  end
end
