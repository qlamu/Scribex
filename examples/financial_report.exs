# mix run examples/financial_report.exs financial_report.pdf
alias Scribex, as: PDF
[path] = System.argv()

# Quarter, revenue and operating expenses in thousands of euros.
quarters = [{"Q1", 125, 102}, {"Q2", 148, 117}, {"Q3", 132, 139}, {"Q4", 184, 128}]
{labels, revenue, expenses} = :lists.unzip3(quarters)
annual_revenue = Enum.sum(revenue)
annual_expenses = Enum.sum(expenses)
profit = annual_revenue - annual_expenses

row = fn {label, income, costs} -> [label, income, costs, income - costs] end

columns = [
  {"Period", {:flex, 1}},
  {"Revenue", 88, :right},
  {"Expenses", 88, :right},
  {"Profit", 88, :right}
]

ink = "#142D46"
blue = "#176D9D"
coral = "#E16D47"
rule = "#D2DFE6"
label = [font: :helvetica_bold, size: 9, character_spacing: 1, color: ink]

doc =
  PDF.new(size: {480, 640}, margin: 32, title: "Keel Works / Financial report 2026")
  |> PDF.row(
    [
      &PDF.paragraph(&1, "KEEL WORKS     /     FINANCIAL REPORT", label),
      &PDF.paragraph(&1, "FY 2026", [align: :right] ++ label)
    ],
    widths: [3, 1]
  )
  |> PDF.space(16)
  |> PDF.container([background: ink, padding: 18], fn panel ->
    panel
    |> PDF.paragraph("OPERATING PROFIT", Keyword.put(label, :color, "#ACDFF6"))
    |> PDF.paragraph("€#{profit},000", font: :times, size: 44, leading: 52, color: "#FFFFFF")
  end)
  |> PDF.space(24)
  |> PDF.paragraph("Quarterly performance", font: :times, size: 25, leading: 32, color: ink)
  |> PDF.paragraph("All figures below in thousands of euros", size: 11, color: blue)
  |> PDF.space(16)
  |> PDF.flow_block(170, fn page, x, y ->
    PDF.chart(page, x, y, :bar, [{"Revenue", revenue}, {"Expenses", expenses}],
      categories: labels,
      width: PDF.content_width(page),
      height: 170,
      colors: [blue, coral],
      grid_color: rule
    )
  end)
  |> PDF.space(20)
  |> PDF.table(columns, Enum.map(quarters, row),
    size: 11,
    leading: 14,
    padding: 7,
    header_fill: ink,
    border_color: rule,
    footer: row.({"Full year", annual_revenue, annual_expenses}),
    footer_fill: "#E1F1FA"
  )

PDF.write!(path, doc)
