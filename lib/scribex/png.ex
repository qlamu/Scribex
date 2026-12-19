defmodule Scribex.PNG do
  @moduledoc false
  import Bitwise
  alias Scribex.PNG.Scanlines

  @channels %{0 => 1, 2 => 3, 3 => 1, 4 => 2, 6 => 4}
  @depths %{0 => [1, 2, 4, 8, 16], 2 => [8, 16], 3 => [1, 2, 4, 8], 4 => [8, 16], 6 => [8, 16]}

  def info!(<<137, "PNG\r\n", 26, 10, data::binary>>) do
    with {"IHDR", <<w::32, h::32, depth, type, 0, 0, interlace>>, rest} <- chunk!(data),
         true <- w in 1..0x7FFFFFFF and h in 1..0x7FFFFFFF and interlace in [0, 1],
         true <- depth in Map.get(@depths, type, []) do
      chunks =
        chunks!(
          rest,
          %{palette: nil, transparency: nil, data: [], data_ended: false, orientation: nil},
          type,
          depth
        )

      colors = if type in [2, 6], do: 3, else: 1
      alpha = alpha_source!(type, depth, chunks.transparency, chunks.palette, colors)
      data = Enum.reverse(chunks.data)
      rows = Scanlines.decode(data, w, h, depth * @channels[type], interlace)
      color_bits = colors * depth
      alpha_bits = if alpha == :channel, do: depth, else: 0

      pixels =
        Enum.map(rows, fn row ->
          color_row(row, type, depth, color_bits, alpha_bits, chunks.palette)
        end)

      mask =
        if alpha do
          samples = Enum.map(rows, &alpha_row(&1, alpha, depth, color_bits))
          unless Enum.all?(samples, &opaque?/1), do: :zlib.compress(samples)
        end

      %{
        width: w,
        height: h,
        orientation: chunks.orientation || 1,
        space: color_space(type, chunks.palette),
        data: :zlib.compress(pixels),
        filter: "/FlateDecode",
        mask: mask
      }
    else
      _ -> raise ArgumentError, "invalid or unsupported PNG header"
    end
  end

  defp chunk!(
         <<length::32, name::binary-size(4), payload::binary-size(length), crc::32, rest::binary>>
       ) do
    unless :erlang.crc32(:erlang.crc32(name), payload) == crc,
      do: raise(ArgumentError, "invalid PNG chunk checksum")

    {name, payload, rest}
  end

  defp chunk!(_), do: raise(ArgumentError, "incomplete PNG chunk")

  defguardp valid_palette(state, type, depth, palette)
            when type in [2, 3, 6] and state.palette == nil and state.transparency == nil and
                   state.data == [] and byte_size(palette) in 3..768 and
                   rem(byte_size(palette), 3) == 0 and
                   (type != 3 or byte_size(palette) <= 3 * (1 <<< depth))

  defp chunks!(bytes, state, type, depth) do
    case chunk!(bytes) do
      {"PLTE", palette, rest} when valid_palette(state, type, depth, palette) ->
        chunks!(rest, %{state | palette: palette}, type, depth)

      {"tRNS", alpha, rest}
      when type in [0, 2, 3] and state.transparency == nil and
             state.data == [] and (type != 3 or state.palette != nil) ->
        chunks!(rest, %{state | transparency: alpha}, type, depth)

      {"IDAT", part, rest} when not state.data_ended and (type != 3 or state.palette != nil) ->
        chunks!(rest, %{state | data: [part | state.data]}, type, depth)

      {"IEND", <<>>, <<>>} when state.data != [] ->
        state

      {<<first, _::binary>> = name, part, rest} when first in ?a..?z and name != "tRNS" ->
        state = ancillary(state, name, part)
        chunks!(rest, %{state | data_ended: state.data != []}, type, depth)

      _ ->
        raise ArgumentError, "invalid PNG chunk or chunk order"
    end
  end

  defp ancillary(%{orientation: nil} = state, "eXIf", tiff),
    do: %{state | orientation: Scribex.EXIF.orientation(tiff)}

  defp ancillary(state, _, _), do: state

  defp color_space(3, palette),
    do: [
      "[/Indexed /DeviceRGB ",
      Integer.to_string(div(byte_size(palette), 3) - 1),
      " <",
      Base.encode16(palette),
      ">]"
    ]

  defp color_space(type, _) when type in [0, 4], do: "/DeviceGray"
  defp color_space(_, _), do: "/DeviceRGB"

  defp alpha_source!(type, _, nil, _, _) when type in [4, 6], do: :channel
  defp alpha_source!(_, _, nil, _, _), do: nil

  defp alpha_source!(3, _, alpha, palette, _) do
    count = div(byte_size(palette), 3)

    unless byte_size(alpha) in 1..count,
      do: raise(ArgumentError, "invalid PNG palette transparency")

    {:palette, alpha <> :binary.copy(<<255>>, count - byte_size(alpha))}
  end

  defp alpha_source!(_, depth, key, _, colors) do
    if byte_size(key) != colors * 2, do: raise(ArgumentError, "invalid PNG transparent color")
    samples = for <<v::16 <- key>>, do: v

    unless Enum.all?(samples, &(&1 < 1 <<< depth)),
      do: raise(ArgumentError, "invalid PNG transparent color")

    {:key, Enum.reduce(samples, 0, fn v, n -> (n <<< depth) + v end)}
  end

  defp color_row(row, 3, depth, _, _, palette) do
    count = div(byte_size(palette), 3)

    for <<index::size(^depth) <- row>>, into: <<>> do
      if index >= count, do: raise(ArgumentError, "invalid PNG palette index")
      <<index>>
    end
  end

  defp color_row(row, _, 8, _, 0, _), do: row

  defp color_row(row, _, depth, color_bits, alpha_bits, _) do
    colors =
      for <<color::size(^color_bits), _::size(^alpha_bits) <- row>>,
        into: <<>>,
        do: <<color::size(color_bits)>>

    if depth == 8,
      do: colors,
      else: for(<<v::size(^depth) <- colors>>, into: <<>>, do: <<scale(v, depth)>>)
  end

  defp alpha_row(row, :channel, depth, color_bits),
    do: for(<<_::size(^color_bits), a::size(^depth) <- row>>, into: <<>>, do: <<scale(a, depth)>>)

  defp alpha_row(row, {:palette, alpha}, depth, _),
    do: for(<<i::size(^depth) <- row>>, into: <<>>, do: <<:binary.at(alpha, i)>>)

  defp alpha_row(row, {:key, key}, _, color_bits),
    do:
      for(<<v::size(^color_bits) <- row>>, into: <<>>, do: if(v == key, do: <<0>>, else: <<255>>))

  # PDF 1.4 uses 8-bit image and mask samples. Round after testing any tRNS key.
  defp scale(v, 16), do: div(v + 128, 257)
  defp scale(v, 8), do: v
  defp scale(v, depth), do: div(v * 255, (1 <<< depth) - 1)

  defp opaque?(<<255, rest::binary>>), do: opaque?(rest)
  defp opaque?(<<>>), do: true
  defp opaque?(_), do: false
end
