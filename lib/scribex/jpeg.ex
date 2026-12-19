defmodule Scribex.JPEG do
  @moduledoc false

  # JPEG frame headers provide the dimensions without decoding image pixels.
  def info!(<<0xFF, 0xD8, data::binary>>) do
    unless byte_size(data) >= 2 and binary_part(data, byte_size(data) - 2, 2) == <<0xFF, 0xD9>>,
      do: raise(ArgumentError, "incomplete JPEG")

    # A truncated frame must not consume the end marker as component data.
    header(binary_part(data, 0, byte_size(data) - 2), nil, nil)
  end

  def info!(_), do: raise(ArgumentError, "expected JPEG image bytes")

  # APP1 may precede or follow the frame. Never scan compressed pixels.
  defp header(_, frame, orientation) when frame != nil and orientation != nil,
    do: Map.put(frame, :orientation, orientation)

  defp header(<<0xFF, 0xFF, _::binary>> = data, frame, orientation),
    do: header(binary_part(data, 1, byte_size(data) - 1), frame, orientation)

  defp header(<<0xFF, marker, length::16, rest::binary>>, frame, orientation)
       when length >= 2 and length - 2 <= byte_size(rest) do
    <<payload::binary-size(^length - 2), tail::binary>> = rest

    case {marker, payload} do
      {0xE1, <<"Exif", 0, 0, tiff::binary>>} ->
        header(tail, frame, orientation || Scribex.EXIF.orientation(tiff))

      {sof, <<8, h::16, w::16, c, components::binary>>}
      when frame == nil and sof in [0xC0, 0xC1, 0xC2] and
             c in [1, 3] and w > 0 and h > 0 and byte_size(components) == c * 3 ->
        info = %{width: w, height: h, space: if(c == 1, do: "DeviceGray", else: "DeviceRGB")}
        header(tail, info, orientation)

      {m, _} when m in 0xE0..0xEF or m in [0xFE, 0xDB, 0xC4, 0xDD] ->
        header(tail, frame, orientation)

      _ when frame != nil ->
        Map.put(frame, :orientation, 1)

      _ ->
        raise ArgumentError, "expected an 8-bit grayscale or RGB JPEG frame"
    end
  end

  defp header(_, nil, _), do: raise(ArgumentError, "invalid JPEG segment")
  defp header(_, frame, _), do: Map.put(frame, :orientation, 1)
end
