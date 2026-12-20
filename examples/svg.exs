# mix run examples/svg.exs svg.pdf
alias Scribex, as: PDF

# A single vector mark in three sizes. The background shows between waves.
mark = """
<svg viewBox="0 0 120 120" xmlns="http://www.w3.org/2000/svg" fill="currentColor">
  <defs>
    <clipPath id="disc"><circle cx="60" cy="32" r="20"/></clipPath>
    <radialGradient id="glow" cx="38%" cy="28%" r="74%">
      <stop offset="0" stop-color="#FFF8C5"/>
      <stop offset="58%" stop-color="#FFBA52"/>
      <stop offset="1" stop-color="#FF7243"/>
    </radialGradient>
    <linearGradient id="tide" x2="0" y2="100%">
      <stop offset="0" stop-color="currentColor"/>
      <stop offset="1" stop-color="#36ABA4"/>
    </linearGradient>
    <linearGradient id="surf">
      <stop offset="0" stop-color="currentColor" stop-opacity="45%"/>
      <stop offset="50%" stop-color="currentColor"/>
      <stop offset="1" stop-color="currentColor" stop-opacity="45%"/>
    </linearGradient>
  </defs>
  <g clip-path="url(#disc)">
    <rect x="40" y="12" width="40" height="40" fill="url(#glow)"/>
    <path d="M38 40 Q49 32 60 40 T82 40 V54 H38 Z" fill="url(#tide)"/>
  </g>
  <path d="M31 32 C31 16 44 3 60 3 S89 16 89 32" fill="none" stroke="currentColor"
        stroke-width="4" stroke-linecap="round" stroke-dasharray="0 10" stroke-dashoffset="-5.5"/>
  <g fill="none" stroke="url(#surf)" stroke-width="7" stroke-linecap="round">
    <path d="M12 61 Q24 49 36 61 T60 61 T84 61 T108 61"/>
    <path d="M18 79 Q28.5 67 39 79 T60 79 T81 79 T102 79"/>
    <path d="M32 98 Q39 89 46 98 T60 98 T74 98 T88 98"/>
  </g>
</svg>
"""

theme = [colors: [ocean: "#123D42", foam: "#E5F4EB", sun: "#FE6B38", paper: "#FFF9EC"]]
label = [font: :helvetica_bold, size: 9, character_spacing: 1.1]

doc =
  PDF.new(size: {420, 510}, title: "Tidepool / Identity", theme: theme)
  |> PDF.rect(0, 0, 420, 510, fill: :paper)
  |> PDF.svg(22, 16, mark, 36, color: :sun)
  |> PDF.text(64, 41, "Tidepool", font: :times_bold, size: 22, color: :ocean)
  |> PDF.text(394, 38, "VISUAL IDENTITY", [color: :ocean, align: :right] ++ label)
  |> PDF.rounded_rect(24, 68, 372, 252, 14, fill: :ocean)
  |> PDF.svg(96, 80, mark, 228, color: :foam)
  |> PDF.rounded_rect(24, 336, 178, 126, 12, fill: :foam)
  |> PDF.svg(53, 339, mark, 120, color: :ocean)
  |> PDF.rounded_rect(218, 336, 178, 126, 12, fill: :sun)
  |> PDF.svg(247, 339, mark, 120, color: :paper)
  |> PDF.text(24, 485, "01   /   COASTAL MARK", [color: :ocean] ++ label)
  |> PDF.text(396, 485, "SVG", [color: :ocean, align: :right] ++ label)

PDF.write!(List.first(System.argv()) || "svg.pdf", doc)
