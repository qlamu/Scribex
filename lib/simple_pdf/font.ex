defmodule SimplePDF.Font do
  @moduledoc false
  alias SimplePDF.{Metrics, TrueType}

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

  def glyphs(text, font) do
    for cp <- String.to_charlist(text) do
      cond do
        cp < 32 or cp in 127..159 ->
          missing!(cp)

        is_map(font) ->
          TrueType.glyph(font, cp)

        true ->
          byte =
            if cp in 32..126 or cp in 160..255,
              do: cp,
              else: Map.get_lazy(@win_ansi, cp, fn -> missing!(cp) end)

          {cp, byte, Metrics.width(font, byte)}
      end
    end
  end

  def missing!(cp) do
    hex = cp |> Integer.to_string(16) |> String.pad_leading(4, "0")
    raise ArgumentError, "font cannot represent U+#{hex}"
  end

  # Assign a CID per Unicode scalar, even when two scalars share a glyph.
  def encode(glyphs, font, state) when is_map(font) do
    {codes, state} =
      Enum.map_reduce(glyphs, state, fn {cp, gid, width}, used ->
        case used do
          %{^cp => {cid, _, _}} ->
            {<<cid::16>>, used}

          _ ->
            cid = map_size(used) + 1
            if cid > 65535, do: raise(ArgumentError, "too many distinct characters in one font")
            {<<cid::16>>, Map.put(used, cp, {cid, gid, width})}
        end
      end)

    {IO.iodata_to_binary(codes), state}
  end

  def encode(glyphs, _, state), do: {for({_, byte, _} <- glyphs, into: <<>>, do: <<byte>>), state}
end
