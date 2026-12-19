# mix run examples/accessible.exs pass.pdf
alias Scribex, as: PDF

opts = [
  pdfua: :ua1,
  lang: "en",
  title: "Reading room pass",
  form_font: :body,
  size: {456, 792},
  margin: 36
]

ink = "#153B38"
accent = "#A53A18"

build = fn doc ->
  doc
  |> PDF.register_font(:body, File.read!(Path.join(__DIR__, "DejaVuSans-subset.ttf")))
  |> PDF.rect(0, 0, 456, 114, fill: ink)
  |> PDF.text(36, 38, "River Street Library", font: :body, size: 13, color: "#FFE1AE")
  |> PDF.text(34, 86, "Reading room pass", font: :body, tag: :h1, size: 33, color: "#FFFFFF")
  |> PDF.space(104)
  |> PDF.paragraph(
    "Complete this form and save a copy. Bring your pass to the front desk on your first visit.",
    font: :body,
    size: 13,
    leading: 20
  )
  |> PDF.text(36, 210, "Full name", font: :body, size: 13, color: ink)
  |> PDF.text_field(36, 220, "name", label: "Full name", width: 384, height: 32, size: 13)
  |> PDF.text(36, 278, "Email address", font: :body, size: 13, color: ink)
  |> PDF.text_field(36, 288, "email", label: "Email address", width: 384, height: 32, size: 13)
  |> PDF.text(36, 346, "Access requests (optional)", font: :body, size: 13, color: ink)
  |> PDF.text_field(36, 356, "requests",
    label: "Access requests (optional)",
    width: 384,
    height: 66,
    size: 13,
    multiline: true
  )
  |> PDF.text(36, 450, "Visit time", font: :body, size: 13, color: ink)
  |> PDF.radio_group(36, 462, "visit", [{"AM", "Morning"}, {"PM", "Afternoon"}],
    label: "Visit time",
    value: "AM",
    spacing: 28
  )
  |> PDF.text(62, 475, "Morning", font: :body, size: 13)
  |> PDF.text(62, 503, "Afternoon", font: :body, size: 13)
  |> PDF.text(36, 540, "Reading room", font: :body, size: 13, color: ink)
  |> PDF.select_field(36, 550, "room", ["Main hall", "Quiet room", "Study room"],
    label: "Reading room",
    width: 384,
    height: 32,
    size: 13
  )
  |> PDF.checkbox(36, 610, "reminder", label: "Send me a renewal reminder")
  |> PDF.text(62, 623, "Send me a renewal reminder", font: :body, size: 13)
  |> PDF.line(36, 654, 420, 654, color: ink)
  |> PDF.text(36, 683, "Your visit", tag: :h2, font: :body, size: 18, color: ink)
  |> PDF.note(147, 666, "Lockers are available at the front desk.", title: "Storage")
  |> PDF.space(528)
  |> PDF.paragraph(
    [
      "Check ",
      {"library hours", link: "https://example.org/hours", color: accent, underline: true},
      " before you travel."
    ],
    font: :body,
    size: 13
  )
end

case System.argv() do
  [path, "--stream"] -> PDF.write_stream!(path, opts, build)
  args -> PDF.write!(List.first(args) || "pass.pdf", build.(PDF.new(opts)))
end
