# mix run examples/resume.exs resume.pdf
alias Scribex, as: PDF
[path] = System.argv()

name = "Lina Moreau"
role = "Exhibition designer"
contact = "Paris, France   /   lina@example.org   /   example.org/lina"

experience = [
  {"2023 – present", "Lead designer", "Atelier Rivage",
   "Designed a travelling exhibition of 80 textile works. Built a modular display system that fits six galleries and packs into one van."},
  {"2020 – 2023", "Exhibition designer", "Musée du Port",
   "Worked with curators and local fishers to turn a collection of navigation tools into a hands-on gallery for school groups."},
  {"2018 – 2020", "Design assistant", "Bureau Nord",
   "Drew floor plans, made scale models and supervised installation for twelve pop-up exhibitions across France."}
]

ink = "#352038"
plum = "#88395C"
label = [font: :helvetica_bold, size: 10, leading: 16, character_spacing: 1.6, color: plum]
body = [size: 12, leading: 18, color: ink]

section = fn doc, title ->
  doc
  |> PDF.space(24)
  |> PDF.flow_block(10, fn page, x, y ->
    PDF.line(page, x, y, x + PDF.content_width(page), y, color: plum)
  end)
  |> PDF.paragraph(title, [tag: :h2] ++ label)
end

# Each date stays beside its description, even when the previous entry wraps.
entry = fn {dates, title, studio, description}, doc ->
  doc
  |> PDF.space(14)
  |> PDF.row(
    [
      &PDF.paragraph(&1, dates, font: :courier, size: 11, leading: 20, color: plum),
      fn detail ->
        detail
        |> PDF.paragraph(title, font: :helvetica_bold, size: 15, leading: 20, color: ink)
        |> PDF.paragraph(studio, font: :times_italic, size: 15, leading: 21, color: plum)
        |> PDF.space(4)
        |> PDF.paragraph(description, body)
      end
    ],
    widths: [1, 3],
    gap: 16
  )
end

doc =
  PDF.new(size: :a4, margin: 48, tagged: true, lang: "en", title: "#{name} / #{role}")
  |> PDF.paragraph(name, tag: :h1, font: :times, size: 56, leading: 63, color: ink)
  |> PDF.paragraph(role, font: :times_italic, size: 24, leading: 32, color: plum)
  |> PDF.space(10)
  |> PDF.paragraph(contact, body)
  |> section.("EXPERIENCE")

education =
  {"2014 – 2018", "Diploma in spatial design", "École des Arts, Lyon",
   "Final project on tactile wayfinding in public museums."}

doc =
  Enum.reduce(experience, doc, entry)
  |> section.("EDUCATION")
  |> then(&entry.(education, &1))
  |> section.("SKILLS")
  |> PDF.space(10)
  |> PDF.paragraph(
    "Scale modelling, technical drawing, exhibition lighting and print production.",
    body
  )
  |> PDF.paragraph("French (native), English (fluent) and Italian (conversational).", body)

PDF.write!(path, doc)
