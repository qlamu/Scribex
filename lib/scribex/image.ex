defmodule Scribex.Image do
  @moduledoc false
  alias Scribex.{Graphics, JPEG, Layout, PNG, Theme}

  @defaults %{height: nil, fit: :contain, align: :center, valign: :middle, radius: 0}

  def draw(doc, x, y, bytes, width, opts) do
    width = Layout.positive!(width, :width)
    options = options!(doc, opts)

    {image, images} =
      case Map.fetch(doc.images, bytes) do
        {:ok, image} ->
          {image, doc.images}

        :error ->
          image = Map.put(image_info!(bytes), :tag, "Im#{map_size(doc.images) + 1}")
          {image, Map.put(doc.images, bytes, image)}
      end

    {{left, top, w, h}, visible} = placement(x, y, width, image.width, image.height, options)

    Layout.op(%{doc | images: images}, [
      "q ",
      clip(doc, visible, options.fit),
      Layout.number(w),
      " 0 0 ",
      Layout.number(h),
      " ",
      Layout.number(left),
      " ",
      Layout.number(doc.height - top - h),
      " cm /",
      image.tag,
      " Do Q\n"
    ])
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

  defp image_info!(<<137, "PNG\r\n", 26, 10, _::binary>> = bytes), do: PNG.info!(bytes)

  defp image_info!(<<0xFF, 0xD8, _::binary>> = bytes) do
    info = JPEG.info!(bytes)
    Map.merge(info, %{space: "/" <> info.space, data: bytes, filter: "/DCTDecode", mask: nil})
  end

  defp image_info!(_), do: raise(ArgumentError, "expected JPEG or PNG image bytes")
end
