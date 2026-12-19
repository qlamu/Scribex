defmodule Scribex.EXIF do
  @moduledoc false

  # JPEG APP1 (after the Exif identifier) and PNG eXIf both start with
  # a TIFF header. Only read the primary image directory, never pointers
  # to thumbnails, other directories or out-of-line data.
  def orientation(<<"II", 42::little-16, offset::little-32, _::binary>> = data),
    do: directory(data, offset, :little)

  def orientation(<<"MM", 42::16, offset::32, _::binary>> = data),
    do: directory(data, offset, :big)

  def orientation(_), do: nil

  defp directory(data, offset, order) when offset >= 8 and offset + 2 <= byte_size(data) do
    <<_::binary-size(^offset), size::binary-size(2), rest::binary>> = data
    count = :binary.decode_unsigned(size, order)

    # Each entry occupies 12 bytes, followed by one next-directory offset.
    if count * 12 + 4 <= byte_size(rest), do: find(rest, count, order)
  end

  defp directory(_, _, _), do: nil

  defp find(_, 0, _), do: nil

  # Orientation is a single inline SHORT.
  defp find(
         <<0x0112::little-16, 3::little-16, 1::little-32, n::little-16, _::binary>>,
         _,
         :little
       )
       when n in 1..8,
       do: n

  defp find(<<0x0112::16, 3::16, 1::32, n::16, _::binary>>, _, :big) when n in 1..8, do: n

  defp find(<<_::96, rest::binary>>, count, order), do: find(rest, count - 1, order)
end
