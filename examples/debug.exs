# mix run examples/debug.exs tmp/debug.pdf
alias Scribex, as: PDF

path = List.first(System.argv()) || "debug.pdf"

doc =
  PDF.new(size: {420, 360}, margin: 30, debug: true, title: "Proof sheet")
  |> PDF.paragraph("Press check", font: :times_bold, size: 28, leading: 34)
  |> PDF.paragraph("ISSUE 04    /    STUDIO PROOF", size: 10, leading: 14)
  |> PDF.space(18)
  |> PDF.container([padding: 10, background: "#F5F2EA"], fn box ->
    PDF.paragraph(box, "Check the trim and the right edge of the folio.", size: 12)
  end)
  |> PDF.space(16)
  |> PDF.table(
    [{"Section", 240}, {"Pages", 120, :right}],
    [["Field notes", "12"], ["Interviews", "24"], ["Index", "4"]],
    borders: :none,
    padding: 8,
    header_fill: "#29334D"
  )
  # The last line deliberately crosses the right edge. Try x = 300.
  |> PDF.text(378, 315, "FOLIO 04", font: :courier_bold, size: 12)

PDF.write!(path, doc)
