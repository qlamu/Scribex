defmodule SimplePDF.QRCode.Codewords do
  @moduledoc false
  import Bitwise

  # ISO/IEC 18004 block parameters, indexed by version. Each pair is
  # {number of blocks, error correction codewords per block}.
  @blocks %{
    l:
      {{1, 7}, {1, 10}, {1, 15}, {1, 20}, {1, 26}, {2, 18}, {2, 20}, {2, 24}, {2, 30}, {4, 18},
       {4, 20}, {4, 24}, {4, 26}, {4, 30}, {6, 22}, {6, 24}, {6, 28}, {6, 30}, {7, 28}, {8, 28},
       {8, 28}, {9, 28}, {9, 30}, {10, 30}, {12, 26}, {12, 28}, {12, 30}, {13, 30}, {14, 30},
       {15, 30}, {16, 30}, {17, 30}, {18, 30}, {19, 30}, {19, 30}, {20, 30}, {21, 30}, {22, 30},
       {24, 30}, {25, 30}},
    m:
      {{1, 10}, {1, 16}, {1, 26}, {2, 18}, {2, 24}, {4, 16}, {4, 18}, {4, 22}, {5, 22}, {5, 26},
       {5, 30}, {8, 22}, {9, 22}, {9, 24}, {10, 24}, {10, 28}, {11, 28}, {13, 26}, {14, 26},
       {16, 26}, {17, 26}, {17, 28}, {18, 28}, {20, 28}, {21, 28}, {23, 28}, {25, 28}, {26, 28},
       {28, 28}, {29, 28}, {31, 28}, {33, 28}, {35, 28}, {37, 28}, {38, 28}, {40, 28}, {43, 28},
       {45, 28}, {47, 28}, {49, 28}},
    q:
      {{1, 13}, {1, 22}, {2, 18}, {2, 26}, {4, 18}, {4, 24}, {6, 18}, {6, 22}, {8, 20}, {8, 24},
       {8, 28}, {10, 26}, {12, 24}, {16, 20}, {12, 30}, {17, 24}, {16, 28}, {18, 28}, {21, 26},
       {20, 30}, {23, 28}, {23, 30}, {25, 30}, {27, 30}, {29, 30}, {34, 28}, {34, 30}, {35, 30},
       {38, 30}, {40, 30}, {43, 30}, {45, 30}, {48, 30}, {51, 30}, {53, 30}, {56, 30}, {59, 30},
       {62, 30}, {65, 30}, {68, 30}},
    h:
      {{1, 17}, {1, 28}, {2, 22}, {4, 16}, {4, 22}, {4, 28}, {5, 26}, {6, 26}, {8, 24}, {8, 28},
       {11, 24}, {11, 28}, {16, 22}, {16, 24}, {18, 24}, {16, 30}, {19, 28}, {21, 28}, {25, 26},
       {25, 28}, {25, 30}, {34, 24}, {30, 30}, {32, 30}, {35, 30}, {37, 30}, {40, 30}, {42, 30},
       {45, 30}, {48, 30}, {51, 30}, {54, 30}, {57, 30}, {60, 30}, {63, 30}, {66, 30}, {70, 30},
       {74, 30}, {77, 30}, {81, 30}}
  }

  @alphabet "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:"
  @values @alphabet |> :binary.bin_to_list() |> Enum.with_index() |> Map.new()
  @powers Stream.iterate(1, fn a ->
            doubled = a <<< 1
            if doubled >= 256, do: bxor(doubled, 0x11D), else: doubled
          end)
          |> Enum.take(255)
  @exp List.to_tuple(@powers ++ @powers)
  @log @powers
       |> Enum.with_index()
       |> Map.new()
       |> then(fn logs ->
         for i <- 0..255, do: Map.get(logs, i, 0)
       end)
       |> List.to_tuple()

  def encode(data, level, version) do
    unless is_map_key(@blocks, level),
      do: raise(ArgumentError, "error_correction must be :l, :m, :q or :h")

    versions =
      case version do
        :auto -> 1..40
        v when v in 1..40 -> [v]
        _ -> raise ArgumentError, "version must be :auto or an integer from 1 to 40"
      end

    # Even the most compact numeric payload cannot exceed 7089 characters.
    if byte_size(data) > 7089, do: raise(ArgumentError, "data exceeds QR capacity")
    {mode, bits, eci} = segment(data)

    version =
      Enum.find(versions, fn v ->
        n = count_bits(mode, v)

        byte_size(data) < 1 <<< n and
          bit_size(eci) + 4 + n + bit_size(bits) <= capacity(v, level) * 8
      end) ||
        raise(
          ArgumentError,
          "data exceeds QR capacity at the selected version and correction level"
        )

    n = count_bits(mode, version)
    header = <<eci::bitstring, mode::4, byte_size(data)::size(n), bits::bitstring>>
    padded = pad(header, capacity(version, level))
    {version, interleave(padded, version, level)}
  end

  defp segment(data) do
    bytes = :binary.bin_to_list(data)

    cond do
      bytes != [] and Enum.all?(bytes, &(&1 in ?0..?9)) ->
        bits =
          bytes
          |> Enum.chunk_every(3)
          |> Enum.reduce(<<>>, fn group, acc ->
            width = 3 * length(group) + 1
            value = List.to_integer(group)
            <<acc::bitstring, value::size(width)>>
          end)

        {1, bits, <<>>}

      bytes != [] and Enum.all?(bytes, &is_map_key(@values, &1)) ->
        bits =
          bytes
          |> Enum.chunk_every(2)
          |> Enum.reduce(<<>>, fn
            [a, b], acc -> <<acc::bitstring, 45 * @values[a] + @values[b]::11>>
            [a], acc -> <<acc::bitstring, @values[a]::6>>
          end)

        {2, bits, <<>>}

      true ->
        eci =
          if Enum.any?(bytes, &(&1 > 127)) and String.valid?(data), do: <<7::4, 26>>, else: <<>>

        {4, data, eci}
    end
  end

  defp count_bits(mode, v) do
    group =
      cond do
        v <= 9 -> 0
        v <= 26 -> 1
        true -> 2
      end

    elem(%{1 => {10, 12, 14}, 2 => {9, 11, 13}, 4 => {8, 16, 16}}[mode], group)
  end

  defp capacity(v, level) do
    {blocks, degree} = elem(@blocks[level], v - 1)
    align = div(v, 7) + 2
    bits = (16 * v + 128) * v + 64
    bits = if v >= 2, do: bits - ((25 * align - 10) * align - 55), else: bits
    div(bits - if(v >= 7, do: 36, else: 0), 8) - blocks * degree
  end

  defp pad(bits, max_bytes) do
    stop = min(4, max_bytes * 8 - bit_size(bits))
    align = rem(8 - rem(bit_size(bits) + stop, 8), 8)
    bytes = <<bits::bitstring, 0::size(stop + align)>>
    left = max_bytes - byte_size(bytes)

    bytes <>
      :binary.copy(<<0xEC, 0x11>>, div(left, 2)) <>
      if(rem(left, 2) == 1, do: <<0xEC>>, else: <<>>)
  end

  defp interleave(data, v, level) do
    {count, degree} = elem(@blocks[level], v - 1)
    short = div(byte_size(data), count)
    short_count = count - rem(byte_size(data), count)

    divisor =
      Enum.reduce(0..(degree - 1), [1], fn power, poly ->
        Enum.zip_with(
          poly ++ [0],
          [0 | Enum.map(poly, &multiply(&1, elem(@exp, power)))],
          &bxor/2
        )
      end)
      |> tl()

    {blocks, <<>>} =
      Enum.map_reduce(1..count, data, fn i, remaining ->
        len = if i <= short_count, do: short, else: short + 1
        <<chunk::binary-size(len), tail::binary>> = remaining
        {{chunk, correction(chunk, divisor)}, tail}
      end)

    {data_blocks, checks} = Enum.unzip(blocks)
    weave(data_blocks) <> weave(checks)
  end

  defp correction(chunk, divisor) do
    Enum.reduce(:binary.bin_to_list(chunk), List.duplicate(0, length(divisor)), fn byte,
                                                                                   [head | tail] ->
      lead = bxor(byte, head)
      Enum.zip_with(tail ++ [0], divisor, fn a, b -> bxor(a, multiply(lead, b)) end)
    end)
    |> :binary.list_to_bin()
  end

  defp weave(blocks) do
    longest = byte_size(List.last(blocks))
    for i <- 0..(longest - 1), b <- blocks, i < byte_size(b), into: <<>>, do: <<:binary.at(b, i)>>
  end

  defp multiply(0, _), do: 0
  defp multiply(_, 0), do: 0
  defp multiply(a, b), do: elem(@exp, elem(@log, a) + elem(@log, b))
end
