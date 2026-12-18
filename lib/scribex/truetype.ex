defmodule Scribex.TrueType do
  @moduledoc false
  import Bitwise

  # Read only the tables needed for horizontal layout and PDF embedding.
  def parse!(<<0, 1, 0, 0, count::16, _::48, rest::binary>> = data) do
    tables =
      for <<tag::binary-size(4), _checksum::32, offset::32,
            length::32 <-
              binary_part(rest, 0, count * 16)>>,
          into: %{} do
        {tag, binary_part(data, offset, length)}
      end

    if Map.has_key?(tables, "fvar"), do: raise(ArgumentError, "use a static TrueType font")
    _outlines = Map.fetch!(tables, "glyf")
    units = u16(tables["head"], 18)
    scale = fn value -> round(value * 1000 / units) end
    os2 = Map.fetch!(tables, "OS/2")

    if (u16(os2, 8) &&& 0x0202) != 0,
      do: raise(ArgumentError, "font embedding is restricted by its fsType flags")

    ascent = scale.(i16(tables["hhea"], 4))
    cap = if u16(os2, 0) >= 2, do: scale.(i16(os2, 88)), else: ascent
    post = Map.fetch!(tables, "post")
    <<_::32, angle::signed-32, _::binary>> = post
    flags = 32 + if(u32(post, 12) != 0, do: 1, else: 0) + if(angle != 0, do: 64, else: 0)

    %{
      data: data,
      tables: tables,
      subset: (u16(os2, 8) &&& 0x0100) == 0,
      kerning: kerning(tables["kern"]),
      name: postscript_name(tables["name"]),
      cmap: cmap(tables["cmap"]),
      units: units,
      metrics: tables["hmtx"],
      metrics_count: u16(tables["hhea"], 34),
      glyph_count: u16(tables["maxp"], 4),
      ascent: ascent,
      descent: scale.(i16(tables["hhea"], 6)),
      cap: cap,
      flags: flags,
      angle: angle / 65_536,
      box: Enum.map([36, 38, 40, 42], &scale.(i16(tables["head"], &1)))
    }
  rescue
    # Keep input bytes out of the public exception stacktrace.
    # credo:disable-for-next-line Credo.Check.Warning.RaiseInsideRescue
    KeyError -> raise ArgumentError, "missing required TrueType table"
  end

  def parse!(_), do: raise(ArgumentError, "expected a standalone static TrueType (.ttf) font")

  defp postscript_name(table) do
    <<_::16, count::16, strings::16, records::binary>> = table

    name =
      Enum.find_value(
        for(
          <<p::16, _::16, _::16, 6::16, len::16, pos::16 <- binary_part(records, 0, count * 12)>>,
          do: {p, binary_part(table, strings + pos, len)}
        ),
        fn {platform, bytes} ->
          value =
            if platform in [0, 3],
              do: :unicode.characters_to_binary(bytes, {:utf16, :big}),
              else: bytes

          if is_binary(value) and String.match?(value, ~r/^[A-Za-z0-9._+-]+$/), do: value
        end
      )

    name || raise(ArgumentError, "missing PostScript font name")
  end

  defp cmap(table) do
    <<0::16, count::16, records::binary>> = table

    candidates =
      for <<p::16, enc::16, offset::32 <- binary_part(records, 0, count * 8)>>,
          p == 0 or (p == 3 and enc in [1, 10]),
          format = u16(table, offset),
          format in [4, 12],
          do: {format, offset}

    case Enum.max(candidates, fn -> nil end) do
      {12, pos} ->
        sub = binary_part(table, pos, u32(table, pos + 4))
        {12, u32(sub, 12), sub}

      {4, pos} ->
        sub = binary_part(table, pos, u16(table, pos + 2))
        {4, div(u16(sub, 6), 2), sub}

      nil ->
        raise ArgumentError, "font needs a Unicode cmap in format 4 or 12"
    end
  end

  def glyph(font, cp) do
    id = lookup(font.cmap, cp)

    if id > 0 and id < font.glyph_count do
      {id, width(font, id)}
    end
  end

  def width(font, id) do
    if id <= 0 or id >= font.glyph_count, do: raise(ArgumentError, "invalid TrueType glyph index")
    advance = u16(font.metrics, min(id, font.metrics_count - 1) * 4)
    round(advance * 1000 / font.units)
  end

  # Horizontal format 0 pairs, kept in their sorted binary representation.
  defp kerning(<<0::16, count::16, tables::binary>>), do: kern_tables(tables, count)
  defp kerning(_), do: []

  defp kern_tables(<<_::16, length::16, coverage::16, data::binary>>, n)
       when n > 0 and length >= 6 and length <= byte_size(data) + 6 do
    <<table::binary-size(^length - 6), rest::binary>> = data
    tail = kern_tables(rest, n - 1)

    case table do
      <<count::16, _::48, pairs::binary>>
      when coverage in [1, 9] and byte_size(pairs) >= count * 6 ->
        [{count, pairs, coverage == 9} | tail]

      _ ->
        tail
    end
  end

  defp kern_tables(_, _), do: []

  def kern(font, left, right) do
    key = left <<< 16 ||| right

    value =
      Enum.reduce(font.kerning, 0, fn {count, pairs, override}, acc ->
        pos = lower_bound(0, count, fn i -> u32(pairs, i * 6) >= key end)

        if pos < count and u32(pairs, pos * 6) == key do
          i16(pairs, pos * 6 + 4) + if(override, do: 0, else: acc)
        else
          acc
        end
      end)

    round(value * 1000 / font.units)
  end

  defp lookup({12, count, sub}, cp) do
    i = lower_bound(0, count, fn i -> u32(sub, 20 + i * 12) >= cp end)

    if i < count and cp >= u32(sub, 16 + i * 12),
      do: u32(sub, 24 + i * 12) + cp - u32(sub, 16 + i * 12),
      else: 0
  end

  defp lookup({4, n, sub}, cp) do
    i = lower_bound(0, n, fn i -> u16(sub, 14 + i * 2) >= cp end)

    if i == n do
      0
    else
      start = u16(sub, 16 + 2 * n + 2 * i)
      delta = i16(sub, 16 + 4 * n + 2 * i)
      pos = 16 + 6 * n + 2 * i
      offset = u16(sub, pos)

      cond do
        cp < start ->
          0

        offset == 0 ->
          cp + delta &&& 0xFFFF

        true ->
          id = u16(sub, pos + offset + 2 * (cp - start))
          if id == 0, do: 0, else: id + delta &&& 0xFFFF
      end
    end
  end

  defp lower_bound(left, right, _) when left == right, do: left

  defp lower_bound(left, right, predicate) do
    mid = div(left + right, 2)

    if predicate.(mid),
      do: lower_bound(left, mid, predicate),
      else: lower_bound(mid + 1, right, predicate)
  end

  defp u16(bin, pos), do: :binary.decode_unsigned(binary_part(bin, pos, 2))
  defp u32(bin, pos), do: :binary.decode_unsigned(binary_part(bin, pos, 4))

  defp i16(bin, pos) do
    <<value::signed-16>> = binary_part(bin, pos, 2)
    value
  end
end
