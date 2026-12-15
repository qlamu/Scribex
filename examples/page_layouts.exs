# mix run examples/page_layouts.exs /tmp/print-run.pdf
alias Scribex, as: PDF
[path] = System.argv()

ink = "#172F3A"
teal = "#00685D"
orange = "#F5A445"

cover = fn page, x, y ->
  width = PDF.content_width(page)

  page
  |> PDF.rect(x, y, width, 118, fill: ink)
  |> PDF.circle(x + width - 18, y + 100, 79, fill: teal)
  |> PDF.circle(x + width - 18, y + 100, 50, fill: orange)
  |> PDF.text(x + 16, y + 25, "RIVER PRESS",
    size: 9,
    character_spacing: 1.6,
    font: :helvetica_bold,
    color: orange
  )
  |> PDF.text(x + 16, y + 77, "Print schedule", font: :times, size: 33, color: "#FFFFFF")
  |> PDF.text(x + 17, y + 98, "January 2027", size: 11, color: "#D3E5E3")
end

header = fn page, x, y ->
  page
  |> PDF.text(x, y + 10, "RIVER PRESS", size: 9, font: :helvetica_bold, color: teal)
  |> PDF.text(x + PDF.content_width(page), y + 10, "January 2027", align: :right, size: 9)
  |> PDF.line(x, y + 20, x + PDF.content_width(page), y + 20, color: teal)
end

opts = [
  title: "January print schedule",
  size: {396, 528},
  margin: 32,
  first_page: [header: {118, cover}, footer: nil],
  header: {34, header},
  footer:
    {14, fn page, x, y -> PDF.text(page, x, y + 10, "Production team", size: 9, color: teal) end},
  page_numbers: [format: "Page {page} of {total}", align: :center]
]

jobs = [
  ["04 Jan", "City gardens", "Guide", "Sewn", 750],
  ["07 Jan", "Estuary walks", "Map", "Folded", 950],
  ["11 Jan", "Winter market", "Poster", "Trimmed", 400],
  ["15 Jan", "Studio visits", "Catalogue", "Sewn", 600],
  ["19 Jan", "Birds of the delta", "Guide", "Sewn", 800],
  ["25 Jan", "The river path", "Map", "Folded", 500]
]

total = Enum.sum(Enum.map(jobs, &List.last/1))
categories = Enum.group_by(jobs, &Enum.at(&1, 2), &List.last/1)

columns = [
  {"Date", 66},
  {"Title", {:flex, 1}},
  {"Format", 85},
  {"Finish", 80},
  {"Copies", 58, :right}
]

PDF.write_stream!(path, opts, fn doc ->
  page =
    doc
    |> PDF.space(28)
    |> PDF.paragraph("#{total} copies across six jobs", font: :times, size: 23, bookmark: true)
    |> PDF.paragraph("Copies by format", size: 10, color: teal, leading: 32)

  categories
  |> Enum.map(fn {name, counts} -> {Enum.sum(counts), name} end)
  |> Enum.sort(:desc)
  |> Enum.reduce(page, fn {copies, name}, page ->
    PDF.flow_block(page, 35, fn page, x, y ->
      page
      |> PDF.text(x, y + 13, name, size: 10)
      |> PDF.rect(x + 65, y + 4, 210 * copies / 1600, 10, fill: teal)
      |> PDF.text(x + PDF.content_width(page), y + 13, to_string(copies), align: :right, size: 10)
    end)
  end)
  |> PDF.space(20)
  |> PDF.paragraph([{"View the job list", link: "#jobs", color: teal, underline: true}])
  |> PDF.add_page(orientation: :landscape)
  |> PDF.table(columns, jobs,
    heading: {"Job list", id: "jobs", bookmark: true, font: :times, size: 23, leading: 36},
    header_fill: ink,
    striped: {"#F0F6F5", "#FFFFFF"},
    borders: :none,
    size: 10,
    padding: 6,
    footer: [{"Total copies", colspan: 4}, total],
    footer_fill: "#CFE7E1"
  )
end)
