# mix run examples/dispatch.exs /tmp/dispatch.pdf
alias SimplePDF, as: PDF

[path] = System.argv()
destinations = ~w(Bordeaux Dijon Grenoble Lille Lyon Nantes Orléans Rennes Rouen Toulouse)

rows =
  for n <- 1..36 do
    date = Date.add(~D[2026-12-01], div(n - 1, 3))

    [
      "EXP-" <> String.pad_leading(to_string(2400 + n), 5, "0"),
      Calendar.strftime(date, "%d/%m"),
      Enum.at(destinations, rem(n - 1, 10)),
      2 + rem(n * 7, 13)
    ]
  end

doc =
  PDF.new(
    title: "Registre des expéditions — Décembre 2026",
    author: "Atelier du Canal",
    margin: {48, 46},
    page_numbers: true
  )
  |> PDF.paragraph("ATELIER DU CANAL",
    font: :helvetica_bold,
    size: 10,
    leading: 26,
    color: "#177064"
  )
  |> PDF.paragraph("Registre des expéditions", font: :times, size: 32, leading: 44)
  |> PDF.paragraph("Du 1 au 12 décembre 2026", size: 12, color: "#435A64", leading: 26)
  |> PDF.paragraph("36 expéditions  •  #{Enum.sum(Enum.map(rows, &List.last/1))} colis",
    font: :helvetica_bold,
    size: 11,
    leading: 24
  )
  |> PDF.table(
    [{"Bordereau", 145}, {"Date", 80}, {"Destination", 179}, {"Colis", 94, :right}],
    rows,
    header_fill: "#15574F",
    size: 10.5,
    leading: 15,
    padding: 6
  )

PDF.write!(path, doc)
