# mix run examples/charts.exs charts.pdf
alias Scribex, as: PDF

theme = [
  colors: [
    ink: "#103F40",
    sea: "#12716A",
    clay: "#CE4A25",
    sand: "#F3C467",
    paper: "#FAF8F1",
    rule: "#CDDAD5"
  ],
  styles: [
    section: [font: :helvetica_bold, size: 12, color: :ink],
    caption: [font: :helvetica, size: 9, color: :ink],
    tag: [font: :helvetica_bold, size: 9, color: :clay, character_spacing: 1]
  ]
]

months = ~w(Jan Feb Mar Apr May Jun)
orders = [{"Shops", [42, 48, 65, 60, 73, 82]}, {"Online", [32, 29, 42, 55, 60, 69]}]
small = [width: 235, height: 128, grid_color: :rule]
mix = [width: 235, height: 180, colors: [:sea, :clay, :sand]]

doc =
  PDF.new(size: {600, 800}, title: "Harbour Coffee / Half-year review", theme: theme)
  |> PDF.rect(0, 0, 600, 800, fill: :paper)
  |> PDF.text(36, 40, "HARBOUR COFFEE", style: :tag)
  |> PDF.text(564, 40, "JAN – JUN   /   2026", style: :tag, align: :right)
  |> PDF.text(34, 86, "Half-year review", font: :times_bold, size: 39, color: :ink)
  |> PDF.line(36, 106, 564, 106, color: :ink)
  |> PDF.text(36, 132, "Orders by channel  /  hundreds", style: :section)
  |> PDF.chart(36, 145, :bar, orders,
    categories: months,
    colors: [:sea, :clay],
    grid_color: :rule,
    width: 528,
    height: 166
  )
  |> PDF.line(36, 330, 564, 330, color: :rule)
  |> PDF.text(36, 358, "Average order  /  EUR", style: :section)
  |> PDF.chart(
    36,
    375,
    :line,
    Enum.zip(months, [14, 16, 15, 19, 17, 21]),
    [colors: [:clay]] ++ small
  )
  |> PDF.text(329, 358, "Active subscriptions", style: :section)
  |> PDF.chart(
    329,
    375,
    :area,
    Enum.zip(months, [220, 290, 330, 310, 390, 480]),
    [colors: [:sea]] ++ small
  )
  |> PDF.line(36, 526, 564, 526, color: :rule)
  |> PDF.text(36, 554, "Sales by product", style: :section)
  |> PDF.chart(36, 570, :pie, [{"Coffee", 58}, {"Food", 26}, {"Other", 16}], mix)
  |> PDF.text(329, 554, "Subscriptions by roast", style: :section)
  |> PDF.chart(329, 570, :donut, [{"Light", 22}, {"Medium", 48}, {"Dark", 30}], mix)
  |> PDF.line(36, 772, 564, 772, color: :ink)

PDF.write!(List.first(System.argv()) || "charts.pdf", doc)
