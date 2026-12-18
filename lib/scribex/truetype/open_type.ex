defmodule Scribex.TrueType.OpenType do
  @moduledoc false
  import Bitwise

  # Offsets in OpenType Layout tables are relative to the containing table.
  # Keep coverage ranges and lookup bodies in the font binary. Never expand
  # ranges, follow recursive lookups or allocate from an unchecked count.
  @sub ~w(ccmp isol fina medi init rlig nukt akhn rphf rkrf half cjct pres abvs blws psts)
  @pos ~w(mark mkmk abvm blwm dist)

  def parse(tables) do
    for script <- ["arab", "dev2"],
        sub = features(tables["GSUB"], script, @sub),
        sub != %{},
        into: %{} do
      {script, Map.merge(sub, features(tables["GPOS"], script, @pos))}
    end
  end

  defp features(nil, _, _), do: %{}

  defp features(table, script, tags) do
    scripts = child(table, 4)
    features = child(table, 6)
    lookups = child(table, 8)

    with {_, offset} <- List.keyfind(records(scripts), script, 0),
         lang = tail(scripts, offset),
         true <- u16(lang, 0) != 0 do
      default = child(lang, 0)
      indices = array(default, 4, 256)
      records = List.to_tuple(records(features))

      for i <- indices,
          i < tuple_size(records) or invalid!(),
          {tag, pos} = elem(records, i),
          tag in tags,
          into: %{} do
        refs = array(tail(features, pos), 2, 128)
        {tag, {lookups, Enum.uniq(refs)}}
      end
    else
      _ -> %{}
    end
  end

  defp records(t) do
    n = count(t, 0, 2048)
    for <<tag::binary-size(4), offset::16 <- slice(t, 2, 6 * n)>>, do: {tag, offset}
  end

  defp lookup(list, index) do
    if index >= u16(list, 0), do: invalid!()
    child(list, 2 + index * 2)
  end

  defp subtables(lookup, fun) do
    n = count(lookup, 4, 512)
    Enum.find_value(0..(n - 1)//1, fn i -> fun.(child(lookup, 6 + i * 2)) end)
  end

  def substitute(ids, plan, tags) do
    Enum.reduce(tags, ids, fn tag, ids ->
      case plan[tag] do
        nil ->
          ids

        {list, refs} ->
          Enum.reduce(refs, ids, fn ref, ids ->
            lookup = lookup(list, ref)
            replace(ids, [], u16(lookup, 0), lookup, list)
          end)
      end
    end)
  end

  defp replace([], acc, _, _, _), do: Enum.reverse(acc)

  defp replace([id | rest], acc, type, lookup, list) do
    result =
      subtables(lookup, fn sub ->
        case type do
          1 -> if gid = single(sub, id), do: {gid, rest}
          4 -> ligature(sub, id, rest)
          6 -> contextual(sub, id, acc, rest, list)
          _ -> nil
        end
      end)

    {gid, tail} = result || {id, rest}
    replace(tail, [gid | acc], type, lookup, list)
  end

  defp single(sub, id) do
    if index = covered(child(sub, 2), id) do
      case u16(sub, 0) do
        1 -> id + u16(sub, 4) &&& 0xFFFF
        2 -> indexed(sub, 4, index)
        _ -> nil
      end
    end
  end

  defp ligature(sub, id, rest) do
    index = u16(sub, 0) == 1 && covered(child(sub, 2), id)

    if index do
      set = tail(sub, indexed(sub, 4, index))
      n = count(set, 0, 512)

      Enum.find_value(0..(n - 1)//1, fn i ->
        lig = child(set, 2 + i * 2)
        size = count(lig, 2, 32)
        if size < 2, do: invalid!()
        tail = components(lig, 4, size - 1, rest)
        if tail, do: {u16(lig, 0), tail}
      end)
    end
  end

  defp components(_, _, 0, ids), do: ids
  defp components(_, _, _, []), do: nil

  defp components(t, pos, n, [id | ids]) do
    if u16(t, pos) == id, do: components(t, pos + 2, n - 1, ids)
  end

  # Chaining format 3 with a single substitution on the first input.
  # Used for width-dependent pre- and post-base vowel shapes.
  defp contextual(sub, id, before, rest, list) do
    with 3 <- u16(sub, 0),
         pos when is_integer(pos) <- matches(sub, 2, before),
         n when n > 0 <- count(sub, pos, 32),
         pos when is_integer(pos) <- matches(sub, pos, [id | rest]),
         pos when is_integer(pos) <- matches(sub, pos, Enum.drop(rest, n - 1)),
         1 <- u16(sub, pos),
         0 <- u16(sub, pos + 2),
         action = lookup(list, u16(sub, pos + 4)),
         1 <- u16(action, 0),
         gid when is_integer(gid) <- subtables(action, &single(&1, id)) do
      {gid, rest}
    else
      _ -> nil
    end
  end

  defp matches(sub, pos, ids) do
    n = count(sub, pos, 32)
    match_coverages(sub, pos + 2, n, ids)
  end

  defp match_coverages(_, pos, 0, _), do: pos
  defp match_coverages(_, _, _, []), do: nil

  defp match_coverages(sub, pos, n, [id | ids]) do
    if covered(child(sub, pos), id), do: match_coverages(sub, pos + 2, n - 1, ids)
  end

  # PairPos format 1 with a single horizontal advance adjustment.
  def distance(%{"dist" => {list, refs}}, left, right) do
    Enum.reduce(refs, 0, fn ref, sum ->
      lookup = lookup(list, ref)

      if u16(lookup, 0) == 2 do
        sum + (subtables(lookup, &pair(&1, left, right)) || 0)
      else
        sum
      end
    end)
  end

  def distance(_, _, _), do: 0

  defp pair(sub, left, right) do
    with 1 <- u16(sub, 0),
         4 <- u16(sub, 4),
         0 <- u16(sub, 6),
         index when is_integer(index) <- covered(child(sub, 2), left),
         set = tail(sub, indexed(sub, 8, index)),
         i when is_integer(i) <- search(set, right, 4, 0, u16(set, 0), 2) do
      <<value::signed-16>> = slice(set, 4 + 4 * i, 2)
      value
    else
      _ -> nil
    end
  end

  # GPOS types 4, 5 and 6 share the mark array. For ligatures the
  # anchor matrix is indexed first by component, then by mark class.
  def attachment(plan, tag, base, mark, component \\ 0) do
    case plan[tag] do
      nil ->
        nil

      {list, refs} ->
        Enum.find_value(refs, fn ref ->
          lookup = lookup(list, ref)
          type = u16(lookup, 0)

          if type in 4..6 do
            subtables(lookup, &anchors(&1, type, base, mark, component))
          end
        end)
    end
  end

  defp anchors(sub, type, base, mark, component) do
    with 1 <- u16(sub, 0),
         m when is_integer(m) <- covered(child(sub, 2), mark),
         b when is_integer(b) <- covered(child(sub, 4), base) do
      marks = child(sub, 8)
      bases = child(sub, 10)
      classes = u16(sub, 6)
      if m >= u16(marks, 0) or b >= u16(bases, 0), do: invalid!()
      class = u16(marks, 2 + 4 * m)
      if class >= classes, do: invalid!()
      {mx, my} = anchor(child(marks, 4 + 4 * m))

      {matrix, row} =
        if type == 5 do
          part = child(bases, 2 + 2 * b)
          {part, component}
        else
          {bases, b}
        end

      if row < u16(matrix, 0) do
        offset = u16(matrix, 2 + 2 * (row * classes + class))

        if offset != 0 do
          {x, y} = anchor(tail(matrix, offset))
          {x - mx, y - my}
        end
      end
    else
      _ -> nil
    end
  end

  defp anchor(t) do
    <<_::16, x::signed-16, y::signed-16>> = slice(t, 0, 6)
    {x, y}
  end

  defp covered(t, id) do
    case u16(t, 0) do
      1 -> search(t, id, 2, 0, u16(t, 2), 4)
      2 -> search(t, id, 6, 0, u16(t, 2), 4)
      _ -> invalid!()
    end
  end

  defp search(_, _, _, lo, lo, _), do: nil

  defp search(t, id, size, lo, hi, start) do
    mid = div(lo + hi, 2)
    pos = start + size * mid
    first = u16(t, pos)

    cond do
      id < first -> search(t, id, size, lo, mid, start)
      size != 6 and id == first -> mid
      size == 6 and id <= u16(t, pos + 2) -> u16(t, pos + 4) + id - first
      true -> search(t, id, size, mid + 1, hi, start)
    end
  end

  defp indexed(t, pos, i) do
    if i >= u16(t, pos), do: invalid!()
    u16(t, pos + 2 + i * 2)
  end

  defp array(t, pos, max) do
    n = count(t, pos, max)
    for <<id::16 <- slice(t, pos + 2, 2 * n)>>, do: id
  end

  defp count(t, pos, max) do
    n = u16(t, pos)
    if n > max, do: invalid!()
    n
  end

  defp slice(t, pos, size) when pos + size <= byte_size(t), do: binary_part(t, pos, size)
  defp slice(_, _, _), do: invalid!()
  defp child(t, pos), do: tail(t, u16(t, pos))

  defp tail(t, pos) when pos > 0 and pos < byte_size(t),
    do: binary_part(t, pos, byte_size(t) - pos)

  defp tail(_, _), do: invalid!()

  defp u16(t, pos) when pos + 2 <= byte_size(t),
    do: :binary.decode_unsigned(binary_part(t, pos, 2))

  defp u16(_, _), do: invalid!()
  defp invalid!, do: raise(ArgumentError, "invalid or oversized OpenType layout table")
end
