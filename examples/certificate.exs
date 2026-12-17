# mix run examples/certificate.exs certificate.pdf "Maya Chen"
alias Scribex, as: PDF

{path, recipient} =
  case System.argv() do
    [path] -> {path, "Maya Chen"}
    [path, name] -> {path, String.trim(name)}
  end

navy = "#163655"
gold = "#B48134"
paper = "#FFF9EA"
label = [font: :helvetica_bold, size: 10, character_spacing: 2, align: :center, color: navy]

doc = PDF.new(size: :letter_landscape, title: "Certificate of completion")
{width, height} = PDF.page_size(doc)
cx = width / 2

# Leave space inside the frame and keep the name legible.
name_style =
  Enum.find_value(58..28//-1, fn size ->
    style = [font: :times_italic, size: size]
    if PDF.measure(doc, recipient, style) <= width - 160, do: style
  end)

if recipient == "" or is_nil(name_style),
  do: raise(ArgumentError, "provide a nonempty name that fits on one line at 28 points")

# Draw the seal as a ring of overlapping petals around the school's initials.
seal = fn page, x, y ->
  Enum.reduce(0..17, page, fn i, layer ->
    PDF.transform(layer, [origin: {x, y}, rotate: i * 10], fn p ->
      PDF.ellipse(p, x, y, 46, 22, stroke: gold, line_width: 1)
    end)
  end)
  |> PDF.circle(x, y, 30, fill: navy)
  |> PDF.circle(x, y, 26, stroke: gold)
  |> PDF.text(x, y + 7, "NB", font: :times, size: 22, color: paper, align: :center)
end

doc =
  doc
  |> PDF.rect(0, 0, width, height, fill: navy)
  |> PDF.rect(14, 14, width - 28, height - 28, stroke: gold)
  |> PDF.rect(24, 24, width - 48, height - 48, fill: paper)
  |> PDF.rect(36, 36, width - 72, height - 72, stroke: gold)
  |> PDF.text(cx, 92, "NORTH BANK SCHOOL OF PRINT", label)
  |> PDF.line(cx - 36, 116, cx + 36, 116, color: gold, width: 2)
  |> PDF.text(cx, 184, "Certificate of completion",
    font: :times,
    size: 48,
    align: :center,
    color: navy
  )
  |> PDF.text(cx, 234, "AWARDED TO", label)
  |> PDF.text(cx, 310, recipient, [color: navy, align: :center] ++ name_style)
  |> PDF.text(cx, 364, "for completing the forty-hour workshop in",
    font: :times_italic,
    size: 19,
    align: :center,
    color: navy
  )
  |> PDF.text(cx, 405, "Letterpress and bookbinding",
    font: :times_bold,
    size: 26,
    align: :center,
    color: navy
  )
  |> seal.(cx, 505)
  |> PDF.text(190, 503, "14 May 2026", font: :times, size: 18, align: :center, color: navy)
  |> PDF.line(102, 515, 278, 515, color: gold)
  |> PDF.text(190, 537, "DATE OF ISSUE", label)
  |> PDF.text(width - 190, 503, "Rosa Bell",
    font: :times_italic,
    size: 22,
    align: :center,
    color: navy
  )
  |> PDF.line(width - 278, 515, width - 102, 515, color: gold)
  |> PDF.text(width - 190, 537, "INSTRUCTOR", label)

PDF.write!(path, doc)
