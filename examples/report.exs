# mix run examples/report.exs report.pdf
# mix run examples/report.exs buffered.pdf buffered
alias Scribex, as: PDF

theme = [
  colors: [
    ink: "#143D37",
    mint: "#E2F3EA",
    line: "#B7D6C9",
    rust: "#B23F20",
    paper: "#FFFFFF",
    stripe: "#F2F8F5"
  ],
  spacing: [gap: 8, inset: 10, section: 16],
  styles: [
    title: [font: :times_bold, size: 29, leading: 38, color: :ink],
    label: [
      extends: :caption,
      font: :helvetica_bold,
      color: :ink,
      size: 8,
      character_spacing: 0.6
    ],
    metric: [extends: :heading, size: 19, leading: 24, color: :ink],
    data: [extends: :body, size: 9, leading: 11, color: :ink]
  ]
]

header = fn page, x, y ->
  page
  |> PDF.circle(x + 4, y + 4, 4, fill: :rust)
  |> PDF.text(x + 16, y + 7, "GROVE   /   ROASTERY", style: :label)
  |> PDF.text(x + PDF.content_width(page), y + 7, "MONTHLY REPORT", style: :label, align: :right)
  |> PDF.line(x, y + 17, x + PDF.content_width(page), y + 17, color: :line)
end

opts = [
  title: "Grove Roastery • October sales",
  theme: theme,
  size: {420, 560},
  margin: 30,
  header: {32, header},
  page_numbers: [style: :label, format: "OCT 2026     /     {page} of {total}"]
]

# Daily sales of two coffee blends, in bags.
sales = for day <- 1..31, do: {day, 25 + rem(day * 17, 29), 14 + rem(day * 7, 23)}
money = fn amount -> "€" <> Integer.to_string(amount) end
total = fn a, b -> 12 * a + 15 * b end
{house, reserve} = Enum.reduce(sales, {0, 0}, fn {_, a, b}, {x, y} -> {x + a, y + b} end)
revenue = money.(total.(house, reserve))

cards =
  for {label, value} <- [
        {"BAGS SOLD", house + reserve},
        {"REVENUE", revenue},
        {"DAYS OPEN", length(sales)}
      ] do
    fn cell ->
      PDF.container(
        cell,
        [background: :mint, border: :line, radius: 7, padding: :inset],
        fn card ->
          card
          |> PDF.paragraph(label, style: :label)
          |> PDF.space(3)
          |> PDF.paragraph(to_string(value), style: :metric)
        end
      )
    end
  end

columns = [
  {"Date", {:flex, 1}},
  {"House", 64, :right},
  {"Reserve", 64, :right},
  {"Bags", 58, :right},
  {"Revenue", 75, :right}
]

rows =
  Stream.map(sales, fn {day, a, b} ->
    ["Oct #{day}", a, b, a + b, money.(total.(a, b))]
  end)

build = fn doc ->
  doc
  |> PDF.row(
    [
      &PDF.paragraph(&1, "Coffee sales", style: :title),
      &PDF.paragraph(&1, "OCTOBER 2026", style: :label, align: :right, color: :rust)
    ],
    widths: [2, 1],
    valign: :middle
  )
  |> PDF.space(:gap)
  |> PDF.grid(3, cards, gap: :gap)
  |> PDF.space(:section)
  |> PDF.table(columns, rows,
    style: :data,
    padding: 5,
    header_fill: :ink,
    border_color: :line,
    striped: {:paper, :stripe},
    footer: ["Total", house, reserve, house + reserve, revenue],
    footer_fill: :mint
  )
end

case System.argv() do
  [path] -> PDF.write_stream!(path, opts, build)
  [path, "buffered"] -> PDF.write!(path, build.(PDF.new(opts)))
end
