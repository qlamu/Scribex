# mix run examples/accessible.exs pass.pdf
alias Scribex, as: PDF

opts = [
  pdfua: :ua1,
  lang: "en",
  title: "Reading room pass",
  form_font: :body,
  size: {456, 540},
  margin: 36
]

ink = "#153B38"
accent = "#A53A18"

doc =
  PDF.new(opts)
  |> PDF.register_font(:body, File.read!(Path.join(__DIR__, "DejaVuSans-subset.ttf")))
  |> PDF.rect(0, 0, 456, 114, fill: ink)
  |> PDF.text(36, 38, "River Street Library", font: :body, size: 13, color: "#FFE1AE")
  |> PDF.text(34, 86, "Reading room pass", font: :body, tag: :h1, size: 33, color: "#FFFFFF")
  |> PDF.space(104)
  |> PDF.paragraph(
    "Fill in both fields and save a copy. Bring your pass to the front desk on your first visit.",
    font: :body,
    size: 13,
    leading: 20
  )
  |> PDF.text(36, 220, "Full name", font: :body, size: 13, color: ink)
  |> PDF.text_field(36, 230, "name", label: "Full name", width: 384, height: 32, size: 13)
  |> PDF.text(36, 296, "Email address", font: :body, size: 13, color: ink)
  |> PDF.text_field(36, 306, "email", label: "Email address", width: 384, height: 32, size: 13)
  |> PDF.checkbox(36, 366, "reminder", label: "Send me a renewal reminder")
  |> PDF.text(62, 379, "Send me a renewal reminder", font: :body, size: 13)
  |> PDF.line(36, 414, 420, 414, color: ink)
  |> PDF.text(36, 449, "Your visit", tag: :h2, font: :body, size: 18, color: ink)
  |> PDF.note(147, 432, "Lockers are available at the front desk.", title: "Storage")
  |> PDF.space(286)
  |> PDF.paragraph(
    [
      "Check ",
      {"library hours", link: "https://example.org/hours", color: accent, underline: true},
      " before you travel."
    ],
    font: :body,
    size: 13
  )

PDF.write!(List.first(System.argv()) || "pass.pdf", doc)
