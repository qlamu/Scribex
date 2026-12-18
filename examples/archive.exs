# mix run examples/archive.exs tmp/archive.pdf
alias Scribex, as: PDF

path = List.first(System.argv()) || "archive.pdf"
font = File.read!(Path.join(__DIR__, "DejaVuSans-subset.ttf"))
ink = "#163E44"
rust = "#A44325"
small = [font: :body, size: 9, character_spacing: 1.2, color: rust]
body = [font: :body, size: 12, color: ink]

opts = [
  pdfa: :a2b,
  size: {456, 556},
  title: "Lac d'Annecy, 1932",
  author: "Alpine Print Collection"
]

PDF.write_stream!(path, opts, fn doc ->
  doc =
    doc
    |> PDF.register_font(:body, font)
    |> PDF.rect(0, 0, 456, 556, fill: "#FCF8ED")
    |> PDF.text(36, 40, "ALPINE PRINT COLLECTION", small)
    |> PDF.text(420, 40, "AP  032", [align: :right] ++ small)
    |> PDF.line(36, 54, 420, 54, color: ink)
    |> PDF.text(34, 101, "Lac d'Annecy", font: :body, size: 34, color: ink)
    |> PDF.text(420, 101, "1932", [align: :right] ++ body)
    |> PDF.rect(36, 128, 384, 218, fill: "#EADAB3")
    |> PDF.circle(311, 188, 37, fill: "#E56339")
    |> PDF.polygon([{36, 224}, {122, 161}, {216, 226}, {266, 195}, {420, 264}, {36, 264}],
      fill: "#749A94"
    )
    |> PDF.polygon([{36, 210}, {188, 259}, {340, 221}, {420, 183}, {420, 266}, {36, 266}],
      fill: ink
    )
    |> PDF.rect(36, 266, 384, 80, fill: "#438B90")

  # Translucent reflections use the same sRGB output intent as the landscape.
  doc =
    for i <- 0..8, reduce: doc do
      page ->
        x = 311 + rem(i * 7, 13) - 6
        y = 271 + i * 8
        w = 34 - 3 * i
        PDF.line(page, x - w, y, x + w, y, color: "#FFEEC3", width: 3, opacity: 0.8)
    end

  doc
  |> PDF.text(36, 376, "MEDIUM", small)
  |> PDF.text(160, 376, "Four-colour screen print on paper", body)
  |> PDF.text(36, 410, "SHEET", small)
  |> PDF.text(160, 410, "480 x 320 mm", body)
  |> PDF.text(36, 444, "PROVENANCE", small)
  |> PDF.text(160, 444, "Gift of the Morel family, 1978", body)
  |> PDF.line(36, 473, 420, 473, color: ink)
  |> PDF.text(36, 504, "STORAGE", small)
  |> PDF.text(160, 504, "Print room, drawer 08, folder 14", body)
end)
