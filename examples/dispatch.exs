# mix run examples/dispatch.exs /tmp/dispatch.pdf
alias Scribex, as: PDF

[path] = System.argv()
destinations = ~w(Bordeaux Dijon Grenoble Lille Lyon Nantes Orléans Rennes Rouen Toulouse)

rows =
  for n <- 1..36 do
    date = Date.add(~D[2026-12-01], div(n - 1, 3))
    reference = "EXP-" <> String.pad_leading(to_string(2400 + n), 5, "0")

    [
      [{reference, color: "#15574F", link: "https://example.com/shipments/#{reference}"}],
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
    page_numbers: true,
    header:
      {44,
       fn page, x, y ->
         PDF.text(page, x, y + 32, "Registre des expéditions",
           font: :times,
           size: 32,
           kerning: true
         )
       end},
    footer:
      {20,
       fn page, x, y ->
         PDF.text(page, x, y + 12, "ATELIER DU CANAL",
           font: :helvetica_bold,
           character_spacing: 0.8,
           size: 10,
           color: "#177064"
         )
       end}
  )
  |> PDF.paragraph(["Du 1", {"er", script: :superscript}, " au 12 décembre 2026"],
    size: 12,
    color: "#435A64",
    leading: 26
  )
  |> PDF.table(
    [
      {"Bordereau", {:flex, 1}},
      {"Date", :auto},
      {"Destination", {:flex, 2}},
      {"Colis", 94, :right}
    ],
    rows,
    heading: {"36 expéditions", id: "expeditions", bookmark: true, size: 11, leading: 24},
    striped: {"#FFFFFF", "#F2F7F6"},
    footer: [{"Total des colis", colspan: 3}, Enum.sum(Enum.map(rows, &List.last/1))],
    footer_fill: "#DAEDE9",
    header_fill: "#15574F",
    size: 10.5,
    leading: 15,
    padding: 6
  )
  |> PDF.space(10)
  |> PDF.paragraph(
    [{"Retour au début du registre", link: "#expeditions", color: "#15574F", underline: true}],
    size: 10
  )

PDF.write!(path, doc)
