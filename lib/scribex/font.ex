defmodule Scribex.Font do
  @moduledoc false
  alias Scribex.{Metrics, TrueType}

  @names %{
    courier: "Courier",
    courier_bold: "Courier-Bold",
    courier_oblique: "Courier-Oblique",
    courier_bold_oblique: "Courier-BoldOblique",
    helvetica: "Helvetica",
    helvetica_bold: "Helvetica-Bold",
    helvetica_oblique: "Helvetica-Oblique",
    helvetica_bold_oblique: "Helvetica-BoldOblique",
    times: "Times-Roman",
    times_italic: "Times-Italic",
    times_bold: "Times-Bold",
    times_bold_italic: "Times-BoldItalic"
  }
  @win_ansi Map.new(
              Enum.zip(
                ~c"€‚ƒ„…†‡ˆ‰Š‹ŒŽ‘’“”•–—˜™š›œžŸ",
                [128] ++ Enum.to_list(130..140) ++ [142] ++ Enum.to_list(145..156) ++ [158, 159]
              )
            )

  # Include the supported WinAnsi repertoire for subsequent form edits.
  @field_codes (Enum.to_list(32..126) ++ Enum.to_list(160..255) ++ Map.keys(@win_ansi))
               |> Enum.sort()
  def field_encoding(font) do
    Enum.reduce(@field_codes, %{}, fn cp, used ->
      case TrueType.glyph(font, cp) do
        nil -> used
        {gid, width} -> Map.put(used, cp, {map_size(used) + 1, gid, width})
      end
    end)
  end

  def standard?(key), do: Map.has_key?(@names, key)
  def base_name(key), do: Map.fetch!(@names, key)

  def lookup!(doc, key) do
    if standard?(key),
      do: key,
      else: Map.get(doc.fonts, key) || raise(ArgumentError, "unknown font #{inspect(key)}")
  end

  def lines(text) when is_binary(text) do
    unless String.valid?(text), do: raise(ArgumentError, "text must be valid UTF-8")

    text
    |> String.normalize(:nfc)
    |> String.replace(["\r\n", "\r"], "\n")
    |> String.replace("\t", "    ")
    |> String.split("\n")
  end

  # Keep the natural width for the PDF font dictionary separately from the
  # line advance, which can include script scaling, spacing and justification.
  def glyphs(text, style) do
    for <<cp::utf8 <- text>> do
      resolve(cp, style, style.fallback)
    end
  end

  # Prefer one face for the complete grapheme. Try the canonical
  # decomposition only if no face covers its NFC spelling.
  def cluster([cp], style) when is_integer(cp) and cp < 128,
    do: [resolve(cp, style, style.fallback)]

  def cluster(codes, style) do
    candidates = [{style.key, style.font} | style.fallback]

    complete(candidates, codes, style) || decomposed(candidates, codes, style) ||
      Enum.map(codes, &resolve(&1, style, style.fallback))
  end

  defp complete(candidates, codes, style) do
    Enum.find_value(candidates, fn {key, font} ->
      if Enum.all?(codes, &glyph(font, display(&1))) do
        selected = %{style | key: key, font: font}
        Enum.map(codes, &resolve(&1, selected, []))
      end
    end)
  end

  defp decomposed(_, [{_, _} | _], _), do: nil

  defp decomposed(candidates, codes, style) do
    parts = codes |> List.to_string() |> String.normalize(:nfd) |> String.to_charlist()
    if parts != codes, do: complete(candidates, parts, style)
  end

  # Respect normal fallback priority, even when only a later face has GSUB.
  def shaping_face(%{font: font, fallback: []}, _, _) when not is_map_key(font, :opentype),
    do: nil

  def shaping_face(style, codes, script) do
    [{style.key, style.font} | style.fallback]
    |> Enum.find(fn {_, font} -> Enum.all?(codes, &glyph(font, &1)) end)
    |> case do
      {key, %{opentype: %{^script => plan}} = font} -> {%{style | key: key, font: font}, plan}
      _ -> nil
    end
  end

  def display({cp, _}), do: cp
  def display(cp), do: cp
  def source({:ot, _, text}), do: text
  def source({_, text}), do: text
  def source(cp), do: <<cp::utf8>>

  # A discretionary break must not require a glyph the font lacks.
  def hyphen(style) do
    Enum.find_value([{style.key, style.font} | style.fallback], fn {key, font} ->
      case glyph(font, ?-) do
        nil -> nil
        {id, width} -> {?-, {%{style | key: key, font: font}, id, width}, width * style.scale}
      end
    end)
  end

  defp resolve(cp, _, _) when is_integer(cp) and (cp < 32 or cp in 127..159), do: missing!(cp)

  defp resolve(cp, style, fallback) do
    case glyph(style.font, display(cp)) do
      {id, width} ->
        {cp, {style, id, width}, width * style.scale}

      nil ->
        case fallback do
          [{key, font} | rest] -> resolve(cp, %{style | key: key, font: font}, rest)
          [] -> missing!(cp)
        end
    end
  end

  defp glyph(font, cp) when is_map(font), do: TrueType.glyph(font, cp)

  defp glyph(font, cp) do
    byte = if cp in 32..126 or cp in 160..255, do: cp, else: Map.get(@win_ansi, cp)
    if byte, do: {byte, Metrics.width(font, byte)}
  end

  def missing!({cp, text}) do
    raise ArgumentError,
          "font lacks Arabic form U+#{Integer.to_string(cp, 16)} for #{inspect(text)}. Supply a font with Arabic Presentation Forms-B"
  end

  def missing!(cp) do
    hex = cp |> Integer.to_string(16) |> String.pad_leading(4, "0")
    raise ArgumentError, "font cannot represent U+#{hex}"
  end

  # Keep the source text in the key even when two codes share a glyph.
  def encode(glyphs, font, state) when is_map(font) do
    {codes, state} =
      Enum.map_reduce(glyphs, state, fn {cp, {_, gid, width}, _}, used ->
        cp =
          case cp do
            {:ot, ^gid, text, _, _} -> {:ot, gid, text}
            _ -> cp
          end

        case used do
          %{^cp => {cid, _, _}} ->
            {<<cid::16>>, used}

          _ ->
            cid = map_size(used) + 1
            if cid > 65_535, do: raise(ArgumentError, "too many distinct characters in one font")
            {<<cid::16>>, Map.put(used, cp, {cid, gid, width})}
        end
      end)

    {IO.iodata_to_binary(codes), state}
  end

  def encode(glyphs, _, state),
    do: {for({_, {_, byte, _}, _} <- glyphs, into: <<>>, do: <<byte>>), state}
end
