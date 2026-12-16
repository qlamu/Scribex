# mix run examples/invoice.exs invoice.pdf
# mix run examples/invoice.exs print.pdf print
alias Scribex, as: PDF

studio = [
  colors: [paper: "#FFFFFF", ink: "#17203C", brand: "#2747CC", rule: "#DADFF2", tint: "#E6EBFF"],
  spacing: [cell: 9, section: 26],
  styles: [
    copy: [extends: :body, color: :ink, leading: 16],
    title: [extends: :heading, size: 45, leading: 68, color: :ink],
    logo: [extends: :heading, size: 15, color: :brand],
    label: [
      extends: :caption,
      font: :helvetica_bold,
      size: 8,
      color: :brand,
      character_spacing: 1
    ],
    note: [extends: :copy, font: :times_italic, size: 17, leading: 22, color: :brand]
  ]
]

print = [
  colors: [paper: "#FFF9EC", ink: "#34251F", brand: "#913A24", rule: "#E2CCB0", tint: "#F5E3CF"],
  spacing: [cell: 8, section: 30],
  styles: [
    copy: [extends: :body, font: :times, size: 12, color: :ink, leading: 16],
    title: [extends: :heading, font: :times_italic, size: 49, leading: 68, color: :brand],
    logo: [extends: :heading, font: :times_bold, size: 17, color: :ink],
    label: [extends: :caption, font: :courier_bold, color: :brand, character_spacing: 0.6],
    note: [extends: :copy, font: :times_italic, size: 17, leading: 22]
  ]
]

{path, theme} =
  case System.argv() do
    [path] -> {path, studio}
    [path, "print"] -> {path, print}
  end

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
  PDF.new(theme: theme, size: {420, 560}, margin: 30, title: "Forma Studio • Invoice 0128")
  |> PDF.rect(0, 0, 420, 560, fill: :paper)
  |> PDF.circle(40, 45, 10, fill: :brand)
  |> PDF.circle(55, 45, 10, fill: :brand, opacity: 0.6)
  |> PDF.text(74, 51, "Forma Studio", style: :logo)
  |> PDF.text(390, 50, "INV-0128", font: :courier, align: :right, color: :ink)
  |> PDF.space(52)
  |> PDF.paragraph("Invoice", style: :title)
  |> PDF.columns([1, 1],
    gap: :cell,
    do: [
      fn col ->
        col
        |> PDF.paragraph("BILL TO", style: :label, leading: 20)
        |> PDF.paragraph("Galerie Lune\nParis, France", style: :copy)
      end,
      fn col ->
        col
        |> PDF.paragraph("ISSUED", style: :label, leading: 20)
        |> PDF.paragraph("01 December 2026\nDue 31 December 2026", style: :copy)
      end
    ]
  )
  |> PDF.space(:section)
  |> PDF.table(
    [{"Service", {:flex, 1}}, {"Qty", 36, :right}, {"Price", 80, :right}, {"Amount", 80, :right}],
    rows,
    style: :copy,
    size: 10,
    leading: 14,
    header_fill: :brand,
    border_color: :rule,
    padding: :cell,
    footer: [{"Total due", colspan: 3}, money.(total)],
    footer_fill: :tint
  )
  |> PDF.space(:section)
  |> PDF.paragraph("Thank you for your business.", style: :note)
  |> PDF.line(30, 507, 390, 507, color: :brand)
  |> PDF.text(30, 525, "FORMA STUDIO   /   PARIS", style: :label)
  |> PDF.text(390, 525, "01", style: :label, align: :right)

PDF.write!(path, doc)
