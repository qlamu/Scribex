# mix run examples/factur_x.exs invoice.pdf examples/factur-x.xml
# The supplied XML and the printed data below describe the same sample sale.
# In an application, obtain both from your invoicing system.
alias Scribex, as: PDF

args = System.argv()
path = Enum.at(args, 0, "invoice.pdf")
xml = File.read!(Enum.at(args, 1, Path.join(__DIR__, "factur-x.xml")))
font = File.read!(Path.join(__DIR__, "DejaVuSans-subset.ttf"))

opts = [
  pdfa: :a3b,
  size: {520, 670},
  title: "Invoice LP-2026-041",
  author: "Lumière Press",
  lang: "en"
]

ink = "#172D40"
blue = "#194BB7"
rule = "#C4CED6"
label = [font: :body, size: 8, character_spacing: 1.1, color: blue]
body = [font: :body, size: 11, color: ink]
right = [align: :right] ++ body

build = fn page ->
  doc =
    page
    |> PDF.register_font(:body, font)
    |> PDF.attach_file("factur-x.xml", xml,
      mime_type: "text/xml",
      relationship: :data,
      modified_at: ~U[2026-09-14 08:00:00Z],
      factur_x: :minimum
    )
    |> PDF.rect(0, 0, 520, 670, fill: "#FCFBF6")
    |> PDF.rect(36, 34, 24, 24, fill: blue)
    |> PDF.line(42, 52, 54, 40, width: 3, color: "#FFFFFF")
    |> PDF.text(70, 52, "Lumière Press", font: :body, size: 17, color: ink)
    |> PDF.text(484, 50, "PRINT STUDIO   /   LYON", [align: :right] ++ label)
    |> PDF.line(36, 78, 484, 78, color: ink)
    |> PDF.text(34, 133, "Invoice", font: :body, size: 40, color: ink)
    |> PDF.text(484, 111, "LP-2026-041", font: :body, size: 16, color: blue, align: :right)
    |> PDF.text(484, 133, "14 September 2026", right)
    |> PDF.text(36, 182, "FROM", label)
    |> PDF.text(36, 204, "Lumière Press", body)
    |> PDF.text(36, 221, "Lyon, France", body)
    |> PDF.text(36, 238, "SIREN 123456782", body)
    |> PDF.text(284, 182, "BILL TO", label)
    |> PDF.text(284, 204, "Atelier Rive", body)
    |> PDF.text(284, 221, "Paris, France", body)
    |> PDF.rect(36, 271, 448, 28, fill: ink)

  rows = [
    {289, "Description", "Qty", "Unit price", "Amount",
     [font: :body, size: 10, color: "#FFFFFF"]},
    {324, "Exhibition catalogues", "100", "6.50", "650.00", body},
    {362, "Folded invitations", "250", "0.80", "200.00", body}
  ]

  doc =
    Enum.reduce(rows, doc, fn {y, item, qty, price, amount, style}, doc ->
      doc
      |> PDF.text(48, y, item, style)
      |> PDF.text(294, y, qty, [align: :right] ++ style)
      |> PDF.text(380, y, price, [align: :right] ++ style)
      |> PDF.text(472, y, amount, [align: :right] ++ style)
    end)

  doc
  |> PDF.line(36, 338, 484, 338, color: rule)
  |> PDF.line(36, 378, 484, 378, color: ink)
  |> PDF.text(36, 409, "PAYMENT DUE", label)
  |> PDF.text(36, 431, "14 October 2026", body)
  |> PDF.text(258, 410, "Net total", body)
  |> PDF.text(472, 410, "EUR 850.00", right)
  |> PDF.text(258, 434, "VAT 20%", body)
  |> PDF.text(472, 434, "EUR 170.00", right)
  |> PDF.text(258, 458, "Gross total", body)
  |> PDF.text(472, 458, "EUR 1020.00", right)
  |> PDF.rect(36, 491, 448, 65, fill: blue)
  |> PDF.text(50, 529, "Amount due", font: :body, size: 15, color: "#FFFFFF")
  |> PDF.text(470, 532, "EUR 1020.00", font: :body, size: 24, align: :right, color: "#FFFFFF")
  |> PDF.text(36, 607, "Use LP-2026-041 as your payment reference.", body)
  |> PDF.line(36, 623, 484, 623, color: rule)
  |> PDF.text(36, 640, "SAMPLE INVOICE", label)
  |> PDF.text(484, 640, "FACTUR-X   /   MINIMUM", [align: :right] ++ label)
end

case Enum.at(args, 2, "stream") do
  "stream" -> PDF.write_stream!(path, opts, build)
  "buffered" -> PDF.write!(path, build.(PDF.new(opts)))
end
