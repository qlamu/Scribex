# mix run examples/images.exs images.pdf
# mix run examples/images.exs images.pdf photo.jpg
# From the repository root, try an Adobe CMYK or YCCK swatch as the photo.
# mix run examples/images.exs images.pdf test/fixtures/cmyk.jpg
# mix run examples/images.exs images.pdf test/fixtures/ycck.jpg
alias Scribex, as: PDF

banner = File.read!(Path.expand("../assets/scribex.png", __DIR__))
theme = [colors: [ink: "#182F35", accent: "#FF7043"], spacing: [corner: 12]]
label = [font: :helvetica_bold, size: 10, color: :ink]
crop = [height: 154, fit: :cover, radius: :corner]

doc =
  PDF.new(size: {500, 524}, title: "Image fitting", theme: theme)
  |> PDF.rect(0, 0, 500, 524, fill: "#F1EFE9")
  |> PDF.text(32, 46, "One image, three views", font: :times_bold, size: 27, color: :ink)
  |> PDF.line(32, 62, 468, 62, color: :accent, width: 2)
  |> PDF.text(32, 86, "Contain  /  Full banner", label)
  |> PDF.rounded_rect(32, 98, 436, 200, 12, fill: :ink)
  |> PDF.image(32, 98, banner, 436, height: 200, fit: :contain)
  |> PDF.text(32, 326, "Cover  /  Left", label)
  |> PDF.text(260, 326, "Cover  /  Right", label)
  |> PDF.image(32, 338, banner, 208, [align: :left] ++ crop)
  |> PDF.image(260, 338, banner, 208, [align: :right] ++ crop)

doc =
  case System.argv() do
    [_, path] ->
      photo = File.read!(path)
      upright = [height: 170, radius: :corner, exif_orientation: true]

      doc
      |> PDF.add_page()
      |> PDF.rect(0, 0, 500, 524, fill: "#F1EFE9")
      |> PDF.text(32, 46, "Photo orientation", font: :times_bold, size: 27, color: :ink)
      |> PDF.line(32, 62, 468, 62, color: :accent, width: 2)
      |> PDF.text(32, 86, "As stored", label)
      |> PDF.text(260, 86, "With EXIF orientation", label)
      |> PDF.image(32, 98, photo, 208, height: 170, radius: :corner)
      |> PDF.image(260, 98, photo, 208, upright)
      |> PDF.text(32, 310, "Cover  /  Top left", label)
      |> PDF.text(260, 310, "Cover  /  Bottom right", label)
      |> PDF.image(32, 322, photo, 208, [fit: :cover, align: :left, valign: :top] ++ upright)
      |> PDF.image(260, 322, photo, 208, [fit: :cover, align: :right, valign: :bottom] ++ upright)

    _ ->
      doc
  end

PDF.write!(List.first(System.argv()) || "images.pdf", doc)
