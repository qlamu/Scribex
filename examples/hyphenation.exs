# mix run examples/hyphenation.exs hyphenation.pdf
alias Scribex, as: PDF

passage =
  "In the greenhouse, a collection of miniature orchids flowers throughout the winter. " <>
    "Each morning the gardeners measure humidity and temperature before opening the ventilation panels. " <>
    "The smallest variations can determine whether a delicate flower lasts for days or weeks."

ink = "#153E35"
accent = "#A53F20"
label = [font: :helvetica_bold, size: 9, character_spacing: 1, color: accent]

column = fn title, language ->
  fn page ->
    opts = [font: :times, size: 16.5, leading: 21, color: ink, hyphenation: language]
    %{line_count: lines} = PDF.measure_paragraph(page, passage, opts)

    page
    |> PDF.paragraph(title, label)
    |> PDF.space(8)
    |> PDF.paragraph(passage, opts)
    |> PDF.space(10)
    |> PDF.paragraph("#{lines} lines", font: :times_italic, size: 12, color: accent)
  end
end

doc =
  PDF.new(size: {440, 468}, margin: 30, title: "Hyphenation in narrow columns")
  |> PDF.rect(0, 0, 440, 468, fill: "#FCF8ED")
  |> PDF.paragraph("TYPE STUDY    /    01", label)
  |> PDF.space(8)
  |> PDF.paragraph("The winter greenhouse", font: :times, size: 32, color: ink, leading: 40)
  |> PDF.line(30, 104, 410, 104, color: ink, width: 0.6)
  |> PDF.space(26)
  |> PDF.columns([1, 1],
    gap: 28,
    do: [column.("DEFAULT", false), column.("US ENGLISH", "en-US")]
  )

PDF.write!(List.first(System.argv()) || "hyphenation.pdf", doc)
