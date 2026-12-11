defmodule SimplePDF.QRCode.Matrix do
  @moduledoc false
  import Bitwise

  def build(version, level, data) do
    size = 17 + 4 * version
    formats = format_positions(size)
    fixed = function_patterns(size, version) |> Map.merge(format_modules(formats, level, 0))
    cells = place_data(fixed, size, data)

    # Keep only the lowest-penalty candidate; ties favor the lower mask.
    0..7
    |> Stream.map(fn mask ->
      format = format_modules(formats, level, mask)

      rows =
        for y <- 0..(size - 1) do
          for x <- 0..(size - 1), into: <<>> do
            value =
              case cells[{x, y}] do
                n when n >= 2 -> bxor(n - 2, mask_bit(mask, x, y))
                fixed -> Map.get(format, {x, y}, fixed)
              end

            <<value>>
          end
        end

      {penalty(rows, size), mask, rows}
    end)
    |> Enum.min_by(&elem(&1, 0))
    |> then(fn {_, mask, rows} -> {mask, rows} end)
  end

  defp function_patterns(n, v) do
    timing = for i <- 0..(n - 1), pos <- [{6, i}, {i, 6}], into: %{}, do: {pos, 1 - rem(i, 2)}

    finders =
      Enum.reduce([{3, 3}, {n - 4, 3}, {3, n - 4}], timing, fn center, cells ->
        square(cells, center, 4, n, fn distance -> distance not in [2, 4] end)
      end)

    centers = alignment_centers(n, v)

    aligned =
      for x <- centers,
          y <- centers,
          {x, y} not in [{6, 6}, {6, n - 7}, {n - 7, 6}],
          reduce: finders do
        cells -> square(cells, {x, y}, 2, n, fn distance -> distance != 1 end)
      end

    aligned = Map.put(aligned, {8, n - 8}, 1)

    if v < 7 do
      aligned
    else
      version_bits = bch(v, 12, 0x1F25)

      Enum.reduce(0..17, aligned, fn i, cells ->
        x = n - 11 + rem(i, 3)
        y = div(i, 3)
        bit = version_bits >>> i &&& 1
        cells |> Map.put({x, y}, bit) |> Map.put({y, x}, bit)
      end)
    end
  end

  defp square(cells, {cx, cy}, radius, n, black?) do
    for dy <- -radius..radius,
        dx <- -radius..radius,
        x = cx + dx,
        y = cy + dy,
        x >= 0 and x < n and y >= 0 and y < n,
        reduce: cells do
      acc -> Map.put(acc, {x, y}, if(black?.(max(abs(dx), abs(dy))), do: 1, else: 0))
    end
  end

  defp alignment_centers(_, 1), do: []

  defp alignment_centers(n, v) do
    count = div(v, 7) + 2
    step = if v == 32, do: 26, else: 2 * div(4 * v + 2 * count + 1, 2 * count - 2)
    [6 | for(i <- (count - 2)..0//-1, do: n - 7 - i * step)]
  end

  # Coordinates of the two copies of each format bit, least significant first.
  defp format_positions(n) do
    vertical =
      for(y <- 0..5, do: {8, y}) ++ [{8, 7}, {8, 8}, {7, 8}] ++ for x <- 5..0//-1, do: {x, 8}

    horizontal = for(i <- 1..8, do: {n - i, 8}) ++ for y <- (n - 7)..(n - 1), do: {8, y}
    Enum.zip(vertical, horizontal)
  end

  defp format_modules(positions, level, mask) do
    level_bits = %{l: 1, m: 0, q: 3, h: 2}[level]
    bits = bxor(bch(level_bits * 8 + mask, 10, 0x537), 0x5412)

    for {{a, b}, i} <- Enum.with_index(positions),
        pos <- [a, b],
        into: %{},
        do: {pos, bits >>> i &&& 1}
  end

  defp bch(value, degree, polynomial) do
    remainder =
      Enum.reduce(1..degree, value, fn _, r ->
        r = r <<< 1
        if r >>> degree == 1, do: bxor(r, polynomial), else: r
      end)

    value <<< degree ||| remainder
  end

  defp place_data(fixed, n, data) do
    # Values 0/1 are fixed function modules. Values 2/3 are maskable data modules.
    pairs = (n - 1)..1//-2 |> Enum.map(fn x -> if x <= 6, do: x - 1, else: x end)

    {cells, <<>>} =
      for {right, stripe} <- Enum.with_index(pairs),
          i <- 0..(n - 1),
          y = if(rem(stripe, 2) == 0, do: n - 1 - i, else: i),
          x <- [right, right - 1],
          not is_map_key(fixed, {x, y}),
          reduce: {fixed, data} do
        {cells, <<bit::1, rest::bitstring>>} -> {Map.put(cells, {x, y}, bit + 2), rest}
        {cells, <<>>} -> {Map.put(cells, {x, y}, 2), <<>>}
      end

    cells
  end

  defp mask_bit(k, x, y) do
    black =
      case k do
        0 -> rem(x + y, 2) == 0
        1 -> rem(y, 2) == 0
        2 -> rem(x, 3) == 0
        3 -> rem(x + y, 3) == 0
        4 -> rem(div(y, 2) + div(x, 3), 2) == 0
        5 -> rem(x * y, 2) + rem(x * y, 3) == 0
        6 -> rem(rem(x * y, 2) + rem(x * y, 3), 2) == 0
        7 -> rem(rem(x + y, 2) + rem(x * y, 3), 2) == 0
      end

    if black, do: 1, else: 0
  end

  defp penalty(rows, n) do
    cols = for x <- 0..(n - 1), do: for(row <- rows, into: <<>>, do: <<:binary.at(row, x)>>)
    linear = Enum.sum(Enum.map(rows ++ cols, &line_penalty/1))

    squares =
      rows
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.reduce(0, fn [a, b], acc ->
        Enum.reduce(1..(n - 1), acc, fn x, total ->
          color = :binary.at(a, x)

          if :binary.at(a, x - 1) == color and :binary.at(b, x - 1) == color and
               :binary.at(b, x) == color,
             do: total + 3,
             else: total
        end)
      end)

    dark = Enum.reduce(rows, 0, fn row, sum -> sum + Enum.sum(:binary.bin_to_list(row)) end)
    linear + squares + 10 * div(abs(20 * dark - 10 * n * n), n * n)
  end

  defp line_penalty(line) do
    runs = line |> :binary.bin_to_list() |> Enum.chunk_by(& &1) |> Enum.map(&length/1)

    same_color =
      Enum.reduce(runs, 0, fn len, acc -> if(len >= 5, do: acc + len - 2, else: acc) end)

    # The white border also counts for the finder-like 1:1:3:1:1 rule.
    border = byte_size(line)
    [first | rest] = if :binary.first(line) == 0, do: runs, else: [0 | runs]
    runs = Enum.reverse([first + border | rest])
    [last | rest] = if :binary.last(line) == 0, do: runs, else: [0 | runs]
    same_color + finder_penalty(Enum.reverse([last + border | rest]))
  end

  defp finder_penalty([left, n, n, center, n, n, right | _] = runs) when center == 3 * n do
    before = if left >= 4 * n and right >= n, do: 40, else: 0
    after_run = if right >= 4 * n and left >= n, do: 40, else: 0
    before + after_run + finder_penalty(tl(tl(runs)))
  end

  defp finder_penalty([_, _ | rest]), do: finder_penalty(rest)
  defp finder_penalty(_), do: 0
end
