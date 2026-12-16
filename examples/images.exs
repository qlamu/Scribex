# mix run examples/images.exs images.pdf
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

PDF.write!(List.first(System.argv()) || "images.pdf", doc)
