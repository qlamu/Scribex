# mix run website/samples/invoice.exs invoice.pdf
alias Scribex, as: PDF
[path] = System.argv()
blue = "#2747CC"
ink = "#17203C"

items = [
  {"Exhibition identity", 1, 1250},
  {"Catalogue design", 1, 860},
  {"Print proofs", 4, 45},
  {"Gallery signage", 2, 175}
]

money = fn value -> "€#{value}.00" end
rows = for {label, count, rate} <- items, do: [label, count, money.(rate), money.(rate * count)]
total = Enum.sum(for {_, count, rate} <- items, do: count * rate)

doc =
  PDF.new(size: {420, 560}, margin: 30, title: "Forma Studio • Invoice 0128")
  |> PDF.rect(0, 0, 420, 560, fill: "#FFFFFF")
  |> PDF.circle(40, 45, 10, fill: blue)
  |> PDF.circle(55, 45, 10, fill: blue, opacity: 0.6)
  |> PDF.text(74, 51, "Forma Studio", font: :helvetica_bold, size: 15, color: blue)
  |> PDF.text(390, 50, "INV-0128", font: :courier, align: :right, color: ink)
  |> PDF.space(52)
  |> PDF.paragraph("Invoice", size: 45, leading: 68, font: :helvetica_bold, color: ink)
  |> PDF.columns([1, 1],
    gap: 10,
    do: [
      fn col ->
        col
        |> PDF.paragraph("BILL TO", size: 8, color: blue, leading: 20, font: :helvetica_bold)
        |> PDF.paragraph("Galerie Lune\nParis, France", leading: 16)
      end,
      fn col ->
        col
        |> PDF.paragraph("ISSUED", size: 8, color: blue, leading: 20, font: :helvetica_bold)
        |> PDF.paragraph("01 December 2026\nDue 31 December 2026", leading: 16)
      end
    ]
  )
  |> PDF.space(26)
  |> PDF.table(
    [{"Service", {:flex, 1}}, {"Qty", 36, :right}, {"Price", 80, :right}, {"Amount", 80, :right}],
    rows,
    header_fill: blue,
    border_color: "#DADFF2",
    padding: 9,
    size: 10,
    footer: [{"Total due", colspan: 3}, money.(total)],
    footer_fill: "#E6EBFF"
  )
  |> PDF.space(32)
  |> PDF.paragraph("Thank you for your business.", font: :times_italic, size: 17, color: blue)
  |> PDF.line(30, 507, 390, 507, color: blue)
  |> PDF.text(30, 525, "FORMA STUDIO   /   PARIS", size: 8, character_spacing: 1, color: blue)
  |> PDF.text(390, 525, "01", size: 9, color: blue, align: :right)

PDF.write!(path, doc)
