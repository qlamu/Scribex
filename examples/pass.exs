# mix run examples/pass.exs pass.pdf
alias Scribex, as: PDF
[path] = System.argv()
ticket = "A-108"
symbol = Scribex.QRCode.encode!("FORMA-2027-#{ticket}", version: 3)
ink = "#24192E"
lemon = "#FBDD59"
purple = "#7046C8"

doc =
  PDF.new(size: {420, 560}, margin: 0, title: "Forma • Design conference pass")
  |> PDF.rect(0, 0, 420, 560, fill: lemon)
  |> PDF.text(25, 38, "DESIGN CONFERENCE",
    font: :helvetica_bold,
    size: 12,
    color: ink,
    character_spacing: 1
  )
  |> PDF.text(395, 38, "2027", font: :helvetica_bold, size: 14, color: ink, align: :right)
  |> PDF.line(25, 53, 395, 53, color: ink, width: 1.5)
  |> PDF.text(17, 179, "Forma",
    size: 135,
    font: :helvetica_bold,
    character_spacing: -8,
    color: ink
  )

doc =
  PDF.clip(doc, {:rect, 0, 201, 420, 190}, fn canvas ->
    Enum.reduce(0..17, canvas, fn i, page ->
      PDF.transform(page, [rotate: i * 10, origin: {210, 296}], fn layer ->
        PDF.ellipse(layer, 210, 296, 246, 40, stroke: purple, line_width: 5)
      end)
    end)
  end)

doc
|> PDF.line(0, 410, 420, 410, color: ink, width: 1.5, dash: {6, 5})
|> PDF.text(25, 447, "ADMIT ONE    /    #{ticket}", size: 11, font: :courier_bold, color: ink)
|> PDF.text(25, 490, "12 May 2027",
  size: 32,
  font: :helvetica_bold,
  character_spacing: -1,
  color: ink
)
|> PDF.text(25, 518, "Studio 04   •   Paris", size: 15, color: ink)
|> PDF.qr_code(286, 428, symbol, module_size: 3)
|> then(&PDF.write!(path, &1))
