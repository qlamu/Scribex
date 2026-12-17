Scribex.new(size: {420, 350}, margin: 30)
|> Scribex.paragraph("Forma Studio", style: :heading, color: "#2747CC")
|> Scribex.paragraph("Invoice 0128", size: 16)
|> Scribex.space(28)
|> Scribex.table(
  [{"Service", 240}, {"Amount", 120, :right}],
  [
    ["Catalogue design", "€860"],
    ["Print proofs", "€180"],
    ["Gallery signage", "€350"]
  ],
  padding: 9,
  header_fill: "#2747CC",
  striped: {"#EEF2FF", "#FFFFFF"}
)
|> Scribex.space(16)
|> Scribex.paragraph("Total    €1,390", font: :helvetica_bold, size: 16, align: :right)
|> Scribex.render()
