defmodule SimplePDF.JPEG do
  @moduledoc false

  # JPEG frame headers provide the dimensions without decoding image pixels.
  def info!(<<0xFF, 0xD8, data::binary>>) do
    unless byte_size(data) >= 2 and binary_part(data, byte_size(data) - 2, 2) == <<0xFF, 0xD9>>,
      do: raise(ArgumentError, "incomplete JPEG")

    frame(data)
  end

  def info!(_), do: raise(ArgumentError, "expected JPEG image bytes")

  defp frame(<<0xFF, 0xFF, rest::binary>>), do: frame(<<0xFF, rest::binary>>)

  defp frame(<<0xFF, marker, length::16, rest::binary>>)
       when length >= 2 and length - 2 <= byte_size(rest) do
    <<payload::binary-size(length - 2), tail::binary>> = rest

    case {marker, payload} do
      {sof, <<8, h::16, w::16, c, components::binary>>}
      when sof in [0xC0, 0xC1, 0xC2] and
             c in [1, 3] and w > 0 and h > 0 and byte_size(components) == c * 3 ->
        %{width: w, height: h, space: if(c == 1, do: "DeviceGray", else: "DeviceRGB")}

      {m, _} when m in 0xE0..0xEF or m in [0xFE, 0xDB, 0xC4, 0xDD] ->
        frame(tail)

      _ ->
        raise ArgumentError, "expected an 8-bit grayscale or RGB JPEG frame"
    end
  end

  defp frame(_), do: raise(ArgumentError, "invalid JPEG segment")
end
