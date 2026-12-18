# mix run examples/shaping.exs tmp/shaping.pdf
alias Scribex, as: PDF

path = List.first(System.argv()) || "shaping.pdf"
arabic = File.read!(Path.join(__DIR__, "NotoSansArabic-subset.ttf"))
devanagari = File.read!(Path.join(__DIR__, "NotoSansDevanagari-subset.ttf"))

ink = "#192F37"
accent = "#A43F20"
label = [font: :courier_bold, size: 11, color: accent, character_spacing: 0.8]
sample = [size: 44, color: ink, direction: :auto, fallback: [:ar, :hi]]
caption = [size: 12, color: ink]

# Both lines are in reading order. Alignment is independent of shaping.
PDF.write_stream!(path, [size: {500, 480}, title: "Two scripts"], fn doc ->
  doc
  |> PDF.register_font(:ar, arabic, shaping: :opentype)
  |> PDF.register_font(:hi, devanagari, shaping: :opentype)
  |> PDF.rect(0, 0, 500, 480, fill: "#FCF6EC")
  |> PDF.text(36, 44, "SCRIBEX   /   TYPE SPECIMEN", label)
  |> PDF.text(34, 96, "Two scripts", font: :times_italic, size: 46, color: ink)
  |> PDF.line(36, 120, 464, 120, color: ink)
  |> PDF.text(36, 150, "01   ARABIC", label)
  |> PDF.text(464, 216, "سَلَام   كِتَاب", [align: :right] ++ sample)
  |> PDF.text(36, 259, "The vowel above lam attaches to the lam-alef ligature.", caption)
  |> PDF.line(36, 284, 464, 284, color: ink)
  |> PDF.text(36, 314, "02   DEVANAGARI", label)
  |> PDF.text(36, 390, "कि   क्षि   शक्ति", sample)
  |> PDF.text(36, 435, "The short i sign moves before the consonant or conjunct.", caption)
end)
