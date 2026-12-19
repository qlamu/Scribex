defmodule Scribex.TrueType.Subset do
  @moduledoc false
  import Bitwise

  def embed(%{subset: false} = font, entries), do: {font, entries}

  # CIDs are already in the page streams. Only remap the glyph indices that
  # the writer will put in CIDToGIDMap and the embedded font program.
  def embed(font, entries) do
    requested = for {_, {_, id, _}} <- entries, do: id
    glyphs = collect([0 | requested], font, %{})
    ids = glyphs |> Map.keys() |> Enum.sort()
    mapping = ids |> Enum.with_index() |> Map.new()
    entries = for {cp, {cid, id, w}} <- entries, do: {cp, {cid, mapping[id], w}}
    {glyf, loca} = outlines(ids, glyphs, mapping)
    tables = font.tables
    count = length(ids)

    data =
      tables
      |> Map.take(["OS/2", "name", "cvt ", "fpgm", "prep", "gasp"])
      |> Map.merge(%{
        "glyf" => glyf,
        "loca" => loca,
        "head" => tables["head"] |> replace(8, <<0::32>>) |> replace(50, <<1::16>>),
        "hhea" => replace(tables["hhea"], 34, <<count::16>>),
        "hmtx" => for(id <- ids, into: <<>>, do: metric(font, id)),
        "maxp" => replace(tables["maxp"], 4, <<count::16>>),
        "cmap" => cmap(entries, font, mapping),
        "post" => <<3::16, 0::16, binary_part(tables["post"], 4, 28)::binary>>
      })
      |> assemble()

    <<seed::binary-size(6), _::binary>> = :erlang.md5(data)
    prefix = for <<n <- seed>>, into: "", do: <<?A + rem(n, 26)>>
    {%{font | data: data, name: prefix <> "+" <> font.name}, entries}
  end

  defp collect([], _, glyphs), do: glyphs

  defp collect([id | rest], font, glyphs) when is_map_key(glyphs, id),
    do: collect(rest, font, glyphs)

  defp collect([id | rest], font, glyphs) do
    if id >= font.glyph_count, do: raise(ArgumentError, "invalid composite glyph index")
    tables = font.tables

    {start, stop} =
      case binary_part(tables["head"], 50, 2) do
        <<0::16>> ->
          <<a::16, b::16>> = binary_part(tables["loca"], id * 2, 4)
          {a * 2, b * 2}

        <<1::16>> ->
          <<a::32, b::32>> = binary_part(tables["loca"], id * 4, 8)
          {a, b}

        _ ->
          raise ArgumentError, "invalid TrueType loca format"
      end

    if stop < start or stop > byte_size(tables["glyf"]),
      do: raise(ArgumentError, "invalid TrueType glyph offsets")

    data = binary_part(tables["glyf"], start, stop - start)

    case data do
      <<n::signed-16, _::64, components::binary>> when n < 0 ->
        parts = [binary_part(data, 0, 10) | components(components)]
        children = for id when is_integer(id) <- parts, do: id
        collect(children ++ rest, font, Map.put(glyphs, id, parts))

      _ ->
        collect(rest, font, Map.put(glyphs, id, data))
    end
  end

  # Preserve component arguments, transforms and trailing instructions verbatim.
  defp components(<<flags::16, id::16, rest::binary>>) do
    args = if (flags &&& 1) == 1, do: 4, else: 2

    transform =
      cond do
        (flags &&& 0x80) != 0 -> 8
        (flags &&& 0x40) != 0 -> 4
        (flags &&& 0x08) != 0 -> 2
        true -> 0
      end

    if byte_size(rest) < args + transform, do: raise(ArgumentError, "truncated composite glyph")
    <<params::binary-size(^args + ^transform), tail::binary>> = rest
    next = if (flags &&& 0x20) != 0, do: components(tail), else: [tail]
    [<<flags::16>>, id, params | next]
  end

  defp components(_), do: raise(ArgumentError, "truncated composite glyph")

  defp remap(bytes, _) when is_binary(bytes), do: bytes

  defp remap(parts, mapping) do
    for part <- parts, into: <<>> do
      if is_integer(part), do: <<Map.fetch!(mapping, part)::16>>, else: part
    end
  end

  defp outlines(ids, glyphs, mapping) do
    {pairs, end_offset} =
      Enum.map_reduce(ids, 0, fn id, offset ->
        bytes = glyphs[id] |> remap(mapping) |> pad()
        {{bytes, <<offset::32>>}, offset + byte_size(bytes)}
      end)

    {glyf, offsets} = Enum.unzip(pairs)
    {IO.iodata_to_binary(glyf), IO.iodata_to_binary([offsets, <<end_offset::32>>])}
  end

  defp metric(%{metrics: metrics, metrics_count: count}, id) when id < count,
    do: binary_part(metrics, id * 4, 4)

  defp metric(%{metrics: metrics, metrics_count: count}, id) do
    advance = binary_part(metrics, (count - 1) * 4, 2)
    bearing = binary_part(metrics, count * 4 + (id - count) * 2, 2)
    advance <> bearing
  end

  # Format 12 covers both BMP and supplementary characters, including aliases.
  defp cmap(entries, font, remapped) do
    # A literal presentation form and a shaped character can use the same
    # outline with different ToUnicode values. The font cmap needs it once.
    # For reordered text the Unicode slice attached to a CID need not name
    # its outline. Only copy original cmap associations for retained glyphs.
    mapping =
      Enum.reduce(entries, %{}, fn
        {{:ot, _, source}, _}, acc ->
          for <<cp::utf8 <- source>>, reduce: acc do
            acc ->
              with {id, _} <- Scribex.TrueType.glyph(font, cp),
                   {:ok, gid} <- Map.fetch(remapped, id) do
                Map.put(acc, cp, gid)
              else
                _ -> acc
              end
          end

        {key, {_, gid, _}}, acc ->
          Map.put(acc, Scribex.Font.display(key), gid)
      end)

    groups =
      for {cp, gid} <- Enum.sort(mapping), into: <<>>, do: <<cp::32, cp::32, gid::32>>

    <<0::16, 1::16, 3::16, 10::16, 12::32, 12::16, 0::16, 16 + byte_size(groups)::32, 0::32,
      map_size(mapping)::32, groups::binary>>
  end

  defp assemble(tables) do
    count = map_size(tables)
    selector = floor(:math.log2(count))
    range = 16 <<< selector
    header = <<1::16, 0::16, count::16, range::16, selector::16, count * 16 - range::16>>

    {records, _} =
      Enum.map_reduce(Enum.sort(tables), 12 + count * 16, fn {tag, bytes}, offset ->
        data = pad(bytes)
        record = <<tag::binary, checksum(data)::32, offset::32, byte_size(bytes)::32>>
        {{tag, offset, record, data}, offset + byte_size(data)}
      end)

    directory = for {_, _, record, _} <- records, do: record
    data = for {_, _, _, bytes} <- records, do: bytes
    font = IO.iodata_to_binary([header, directory, data])
    {"head", offset, _, _} = List.keyfind(records, "head", 0)
    replace(font, offset + 8, <<0xB1B0AFBA - checksum(font)::32>>)
  end

  defp checksum(data) do
    for <<word::32 <- data>>, reduce: 0 do
      sum -> sum + word &&& 0xFFFFFFFF
    end
  end

  defp pad(bytes), do: bytes <> :binary.copy(<<0>>, rem(4 - rem(byte_size(bytes), 4), 4))

  defp replace(data, offset, value) do
    <<prefix::binary-size(^offset), _::binary-size(byte_size(^value)), tail::binary>> = data
    prefix <> value <> tail
  end
end
