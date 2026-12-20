defmodule Scribex.Image do
  @moduledoc false
  alias Scribex.{Graphics, JPEG, Layout, PNG, Theme}

  @defaults %{
    height: nil,
    fit: :contain,
    align: :center,
    valign: :middle,
    radius: 0,
    exif_orientation: false
  }

  def draw(doc, x, y, bytes, width, opts) do
    width = Layout.positive!(width, :width)
    options = options!(doc, opts)

    {image, images} =
      case Map.fetch(doc.images, bytes) do
        {:ok, image} ->
          {image, doc.images}

        :error ->
          image = Map.put(image_info!(bytes, doc.pdfa), :tag, "Im#{map_size(doc.images) + 1}")
          {image, Map.put(doc.images, bytes, image)}
      end

    orientation = if options.exif_orientation, do: image.orientation, else: 1

    {sw, sh} =
      if orientation >= 5, do: {image.height, image.width}, else: {image.width, image.height}

    {{left, top, w, h}, visible} = placement(x, y, width, sw, sh, options)

    Layout.op(%{doc | images: images}, [
      "q ",
      clip(doc, visible, options.fit),
      matrix(orientation, left, doc.height - top - h, w, h),
      " cm /",
      image.tag,
      " Do Q\n"
    ])
  end

  # Map the image's unit square into the fitted rectangle in PDF coordinates
  # (origin at bottom left). The clip is already in display coordinates.
  defp matrix(orientation, x, y, w, h) do
    values =
      case orientation do
        1 -> [w, 0, 0, h, x, y]
        2 -> [-w, 0, 0, h, x + w, y]
        3 -> [-w, 0, 0, -h, x + w, y + h]
        4 -> [w, 0, 0, -h, x, y + h]
        5 -> [0, -h, -w, 0, x + w, y + h]
        6 -> [0, -h, w, 0, x, y + h]
        7 -> [0, h, w, 0, x, y]
        8 -> [0, h, -w, 0, x + w, y]
      end

    Enum.map_intersperse(values, " ", &Layout.number/1)
  end

  # Both bitmap and vector sources use the same fitting and alignment rules.
  def placement(x, y, width, source_width, source_height, options) do
    natural_height = width * source_height / source_width
    height = options.height || natural_height

    {w, h} =
      if (options.fit == :contain and natural_height > height) or
           (options.fit == :cover and natural_height < height) do
        {height * source_width / source_height, height}
      else
        {width, natural_height}
      end

    left = x + offset(width - w, options.align)
    top = y + offset(height - h, options.valign)
    visible = if options.fit == :cover, do: {x, y, width, height}, else: {left, top, w, h}

    {{left, top, w, h}, outline(visible, options.radius)}
  end

  defp outline({x, y, w, h}, radius) when radius > 0,
    do: {:rounded_rect, x, y, w, h, min(radius, min(w, h) / 2)}

  defp outline({x, y, w, h}, _), do: {:rect, x, y, w, h}

  def options!(_, []), do: @defaults

  def options!(doc, opts) do
    unless Keyword.keyword?(opts),
      do: raise(ArgumentError, "image options must be a keyword list")

    Keyword.validate!(opts, Map.keys(@defaults))

    if not Keyword.has_key?(opts, :height) and
         Enum.any?([:fit, :align, :valign], &Keyword.has_key?(opts, &1)),
       do: raise(ArgumentError, "image fit, align and valign require :height")

    options = Map.merge(@defaults, Map.new(opts))

    unless is_boolean(options.exif_orientation),
      do: raise(ArgumentError, "image exif_orientation must be boolean")

    if Keyword.has_key?(opts, :height), do: Layout.positive!(options.height, :height)
    radius = Theme.points(doc.theme, options.radius)

    unless options.fit in [:contain, :cover],
      do: raise(ArgumentError, "image fit must be :contain or :cover")

    unless options.align in [:left, :center, :right],
      do: raise(ArgumentError, "image align must be :left, :center or :right")

    unless options.valign in [:top, :middle, :bottom],
      do: raise(ArgumentError, "image valign must be :top, :middle or :bottom")

    unless is_number(radius) and radius >= 0,
      do: raise(ArgumentError, "image radius must be nonnegative")

    %{options | radius: radius}
  end

  # Positive space positions a contained image. Negative space selects a crop.
  defp offset(0, _), do: 0
  defp offset(_, edge) when edge in [:left, :top], do: 0
  defp offset(space, edge) when edge in [:right, :bottom], do: space
  defp offset(space, _), do: space / 2

  # A contained rectangular bitmap clips itself to the image boundary.
  defp clip(_, {:rect, _, _, _, _}, :contain), do: []
  defp clip(doc, outline, _), do: [Graphics.path(doc, outline), "W n "]

  defp image_info!(<<137, "PNG\r\n", 26, 10, _::binary>> = bytes, _), do: PNG.info!(bytes)

  defp image_info!(<<0xFF, 0xD8, _::binary>> = bytes, pdfa) do
    info = JPEG.info!(bytes)

    if pdfa && info.space == "DeviceCMYK" do
      raise ArgumentError,
            "PDF/A uses an sRGB output intent. Convert CMYK or YCCK JPEGs to sRGB first"
    end

    Map.merge(info, %{space: "/" <> info.space, data: bytes, filter: "/DCTDecode", mask: nil})
  end

  defp image_info!(_, _), do: raise(ArgumentError, "expected JPEG or PNG image bytes")
end
