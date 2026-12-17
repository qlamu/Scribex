Scribex.new(size: {300, 360}, margin: 36, page_numbers: true)
|> Scribex.paragraph("The night train", font: :times_italic, size: 30)
|> Scribex.space(18)
|> Scribex.paragraph(
  "At midnight, a station appeared in the orchard. The last train was still waiting.",
  font: :times,
  size: 17,
  leading: 24
)
|> Scribex.add_page()
|> Scribex.paragraph(
  "She stepped aboard with two apples and a ticket dated tomorrow.",
  font: :times,
  size: 17,
  leading: 24
)
|> Scribex.space(18)
|> Scribex.paragraph("To be continued…", style: :caption)
|> Scribex.render()
