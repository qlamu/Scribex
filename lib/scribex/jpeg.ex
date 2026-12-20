defmodule Scribex.JPEG do
  @moduledoc false

  # JPEG frame headers provide the dimensions without decoding image pixels.
  def info!(<<0xFF, 0xD8, data::binary>>) do
    unless byte_size(data) >= 2 and binary_part(data, byte_size(data) - 2, 2) == <<0xFF, 0xD9>>,
      do: raise(ArgumentError, "incomplete JPEG")

    # A truncated frame must not consume the end marker as component data.
    header(binary_part(data, 0, byte_size(data) - 2), nil, nil, nil)
  end

  def info!(_), do: raise(ArgumentError, "expected JPEG image bytes")

  # APP1 and APP14 may precede or follow the frame. For four components
  # check the entire header for conflicting Adobe markers, even after EXIF.
  defp header(_, %{space: space} = frame, orientation, _)
       when space != "DeviceCMYK" and orientation != nil,
       do: Map.put(frame, :orientation, orientation)

  defp header(<<0xFF, 0xFF, _::binary>> = data, frame, orientation, adobe),
    do: header(binary_part(data, 1, byte_size(data) - 1), frame, orientation, adobe)

  defp header(<<0xFF, marker, length::16, rest::binary>>, frame, orientation, adobe)
       when length >= 2 and length - 2 <= byte_size(rest) do
    <<payload::binary-size(^length - 2), tail::binary>> = rest

    case {marker, payload} do
      {0xE1, <<"Exif", 0, 0, tiff::binary>>} ->
        header(tail, frame, orientation || Scribex.EXIF.orientation(tiff), adobe)

      {0xEE, <<"Adobe", fields::binary>>} ->
        header(tail, frame, orientation, transform(adobe, fields))

      {sof, _} when frame == nil and sof in [0xC0, 0xC1, 0xC2] ->
        header(tail, frame!(payload), orientation, adobe)

      {m, _} when m in 0xE0..0xEF or m in [0xFE, 0xDB, 0xC4, 0xDD] ->
        header(tail, frame, orientation, adobe)

      {0xDA, <<count, scan::binary>>} when count in 1..4 and byte_size(scan) == count * 2 + 3 ->
        finish(frame, orientation, adobe)

      _ ->
        incomplete(frame, orientation)
    end
  end

  defp header(_, frame, orientation, _), do: incomplete(frame, orientation)

  defp frame!(<<8, h::16, w::16, c, components::binary>>)
       when c in [1, 3, 4] and w > 0 and h > 0 and byte_size(components) == c * 3,
       do: %{width: w, height: h, space: space(c)}

  defp frame!(_), do: raise(ArgumentError, "expected an 8-bit grayscale, RGB or CMYK JPEG frame")

  defp space(1), do: "DeviceGray"
  defp space(3), do: "DeviceRGB"
  defp space(4), do: "DeviceCMYK"

  # Version and both flag words precede the transform byte.
  defp transform(nil, <<_::48, value>>) when value in [0, 2], do: value
  defp transform(_, _), do: :invalid

  # Older grayscale and RGB callers only needed a complete frame header.
  defp incomplete(%{space: "DeviceCMYK"}, _),
    do: raise(ArgumentError, "invalid CMYK JPEG header before first scan")

  defp incomplete(frame, orientation), do: finish(frame, orientation, nil)

  defp finish(nil, _, _), do: raise(ArgumentError, "invalid or unsupported JPEG frame or segment")

  defp finish(%{space: "DeviceCMYK"}, _, adobe) when adobe not in [0, 2] do
    raise ArgumentError,
          "four-component JPEG requires one Adobe APP14 marker with transform 0 (CMYK) or 2 (YCCK) before the first scan"
  end

  defp finish(frame, orientation, _), do: Map.put(frame, :orientation, orientation || 1)
end
