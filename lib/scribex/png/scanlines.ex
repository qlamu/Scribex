defmodule Scribex.PNG.Scanlines do
  @moduledoc false
  import Bitwise

  # {first x, first y, x stride, y stride} for each Adam7 pass.
  @adam7 [
    {0, 0, 8, 8},
    {4, 0, 8, 8},
    {0, 4, 4, 8},
    {2, 0, 4, 4},
    {0, 2, 2, 4},
    {1, 0, 2, 2},
    {0, 1, 1, 2}
  ]

  def decode(data, width, height, bits, interlace) do
    passes = if interlace == 0, do: [{0, 0, 1, 1}], else: @adam7

    sizes =
      Enum.map(passes, fn {x, y, dx, dy} ->
        {div(width + dx - 1 - x, dx), div(height + dy - 1 - y, dy)}
      end)

    expected = Enum.sum(for {w, h} <- sizes, w > 0, do: h * (1 + div(w * bits + 7, 8)))
    raw = inflate!(data, expected)

    {rows, <<>>} =
      Enum.map_reduce(sizes, raw, fn {w, h}, input ->
        row_bytes = div(w * bits + 7, 8)

        if w == 0 or h == 0 do
          {[], input}
        else
          previous = :binary.copy(<<0>>, row_bytes)
          read_rows(h, input, previous, div(bits + 7, 8), [])
        end
      end)

    if interlace == 0 do
      [rows] = rows

      Enum.map(rows, fn row ->
        <<pixels::bitstring-size(^width * ^bits), _::bitstring>> = row
        pixels
      end)
    else
      passes =
        Enum.zip_with(passes, rows, fn geometry, rows -> {geometry, List.to_tuple(rows)} end)
        |> List.to_tuple()

      for y <- 0..(height - 1) do
        for x <- 0..(width - 1), into: <<>> do
          {{x0, y0, dx, dy}, lines} = elem(passes, pass_at(x, y))
          row = elem(lines, div(y - y0, dy))
          offset = div(x - x0, dx) * bits
          <<_::size(^offset), pixel::size(^bits), _::bitstring>> = row
          <<pixel::size(bits)>>
        end
      end
    end
  end

  defp pass_at(x, y) do
    cond do
      rem(y, 2) == 1 -> 6
      rem(x, 2) == 1 -> 5
      rem(y, 4) == 2 -> 4
      rem(x, 4) == 2 -> 3
      rem(y, 8) == 4 -> 2
      rem(x, 8) == 4 -> 1
      true -> 0
    end
  end

  defp inflate!(data, expected) do
    z = :zlib.open()

    try do
      :ok = :zlib.inflateInit(z)
      chunks = inflate_chunks(z, data, expected, [])
      :ok = :zlib.inflateEnd(z)
      IO.iodata_to_binary(chunks)
    rescue
      # Keep input bytes out of the public exception stacktrace.
      # credo:disable-for-next-line Credo.Check.Warning.RaiseInsideRescue
      ErlangError -> raise ArgumentError, "invalid PNG compressed data"
    after
      :zlib.close(z)
    end
  end

  defp inflate_chunks(z, data, remaining, acc) do
    {status, chunk} =
      case :zlib.safeInflate(z, data) do
        {:need_dictionary, _, _} -> raise ArgumentError, "PNG data uses a preset dictionary"
        result -> result
      end

    remaining = remaining - IO.iodata_length(chunk)

    cond do
      remaining < 0 -> raise ArgumentError, "PNG data exceeds declared dimensions"
      status == :continue -> inflate_chunks(z, <<>>, remaining, [chunk | acc])
      remaining == 0 -> Enum.reverse([chunk | acc])
      true -> raise ArgumentError, "incomplete PNG scanlines"
    end
  end

  defp read_rows(0, rest, _, _, acc), do: {Enum.reverse(acc), rest}

  defp read_rows(count, input, previous, stride, acc) do
    <<filter, row::binary-size(byte_size(^previous)), rest::binary>> = input

    row =
      case filter do
        0 ->
          row

        n when n in 1..4 ->
          unfilter(row, previous, n, stride, (1 <<< (8 * stride)) - 1, 0, 0, <<>>)

        _ ->
          raise ArgumentError, "invalid PNG scanline filter"
      end

    read_rows(count - 1, rest, row, stride, [row | acc])
  end

  # The two registers hold one pixel of reconstructed bytes from each row.
  defp unfilter(<<>>, <<>>, _, _, _, _, _, acc), do: acc

  defp unfilter(
         <<v, rest::binary>>,
         <<up, above::binary>>,
         filter,
         stride,
         mask,
         lefts,
         corners,
         acc
       ) do
    shift = 8 * (stride - 1)
    left = lefts >>> shift

    predictor =
      case filter do
        1 -> left
        2 -> up
        3 -> div(left + up, 2)
        4 -> paeth(left, up, corners >>> shift)
      end

    byte = v + predictor &&& 255

    unfilter(
      rest,
      above,
      filter,
      stride,
      mask,
      (lefts <<< 8) + byte &&& mask,
      (corners <<< 8) + up &&& mask,
      <<acc::binary, byte>>
    )
  end

  defp paeth(a, b, c) do
    p = a + b - c
    da = abs(p - a)
    db = abs(p - b)
    dc = abs(p - c)

    cond do
      da <= db and da <= dc -> a
      db <= dc -> b
      true -> c
    end
  end
end
