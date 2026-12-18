# mix run examples/advanced_tables.exs inventory.pdf
alias Scribex, as: PDF
[path] = System.argv()

ink = "#183C40"
teal = "#376C70"
rust = "#A73314"

header = fn page, x, y ->
  page
  |> PDF.rect(x, y, 9, 9, fill: rust)
  |> PDF.text(x + 16, y + 8, "PIER NINE   /   WORKSHOP",
    font: :helvetica_bold,
    size: 9,
    color: ink
  )
  |> PDF.text(x + PDF.content_width(page), y + 8, "STOCKTAKE    /    DEC 2026",
    align: :right,
    size: 9,
    color: teal
  )
  |> PDF.line(x, y + 18, x + PDF.content_width(page), y + 18, color: teal)
end

# Each kit needs one piece of each part. The scarcer part limits output.
kits = [
  {:group, "Lighting   /   Assembly bench 01"},
  {"Wall light", "Shade", 48, "Bracket", 42, 40},
  {"Reading lamp", "Arm", 26, "Base", 32, 30},
  {"Pendant", "Cable", 50, "Socket", 50, 50},
  {"Floor lamp", "Stem", 18, "Foot", 21, 15},
  {:group, "Furniture   /   Assembly bench 02"},
  {"Dining chair", "Seat", 56, "Frame", 58, 60},
  {"Oak stool", "Top", 25, "Tripod", 22, 20},
  {"Coffee table", "Slab", 15, "Base", 20, 15},
  {"Side table", "Tray", 24, "Stand", 27, 24},
  {"Writing desk", "Desktop", 12, "Trestle set", 9, 12},
  {"Bookshelf", "Shelf set", 18, "Upright set", 22, 16},
  {"Hall bench", "Seat", 14, "Frame", 10, 10},
  {"Coat rack", "Rail", 28, "Hook set", 24, 25},
  {"Bedside unit", "Cabinet", 12, "Drawer", 12, 10}
]

rows =
  Stream.map(kits, fn
    {:group, _} = group ->
      group

    {name, a, n, b, m, target} ->
      parts =
        PDF.nested_table([{"Part", {:flex, 1}}, {"Stock", 42, :right}], [[a, n], [b, m]],
          size: 8,
          leading: 10,
          padding: 2,
          color: ink,
          header_fill: teal,
          border_color: "#CDDEDC"
        )

      [name, parts, target, min(n, m) - target]
  end)

style = fn
  delta, _, 4 when delta < 0 ->
    [font: :helvetica_bold, color: rust, background: "#FCE6DB", valign: :middle]

  _, _, 1 ->
    [font: :helvetica_bold, valign: :middle]

  _, _, _ ->
    [valign: :middle]
end

columns = [
  {"Product", 110},
  {"Components", {:flex, 1}},
  {"Target", 60, :right},
  {"Balance", 64, :right}
]

opts = [
  size: {460, 580},
  margin: 30,
  header: {32, header},
  page_numbers: true,
  title: "Pier Nine / Kit inventory"
]

PDF.write_stream!(path, opts, fn doc ->
  doc
  |> PDF.paragraph("Kit inventory", font: :times_bold, size: 28, leading: 36, color: ink)
  |> PDF.paragraph("Balance shows complete kits above or below target. Shortages appear in red.",
    size: 10,
    color: teal
  )
  |> PDF.space(14)
  |> PDF.table(columns, rows,
    cell_style: style,
    group_fill: "#C9E5DC",
    header_fill: ink,
    color: ink,
    striped: {"#FFFFFF", "#F2F7F6"},
    size: 10,
    leading: 12,
    padding: 5
  )
end)
