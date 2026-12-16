# mix run examples/forms.exs forms.pdf
alias Scribex, as: PDF

theme = [
  colors: [ink: "#191429", violet: "#5221C8", lime: "#DDFF63", lilac: "#ECE6FF", white: "#FFFFFF"],
  styles: [
    title: [font: :helvetica_bold, size: 60, character_spacing: -3, color: :white],
    heading: [font: :helvetica_bold, size: 22, character_spacing: -0.8, color: :violet],
    label: [font: :courier_bold, size: 11, character_spacing: 0.6, color: :ink],
    body: [font: :helvetica, size: 13, color: :ink]
  ]
]

# Tapered cuts in a solid silhouette give the print its whiskers and fur.
print = """
<svg viewBox="0 0 240 210" fill="currentColor">
  <circle cx="120" cy="111" r="85" fill="#BFA8FF"/>
  <path d="M37 210 Q43 176 69 158 Q43 136 50 96 L46 13 L94 56
           Q122 48 147 55 L196 9 L190 94 Q199 135 171 158 Q199 174 205 210Z"/>
  <path fill="#BFA8FF" d="M57 37 L83 61 L62 74Z M185 33 L158 61 L179 73Z
           M97 65 L105 88 L104 64Z M115 61 L121 91 L123 61Z M135 64 L135 86 L142 65Z
           M61 172 Q75 177 87 197 L68 182Z M78 168 L103 202 L88 172Z
           M99 174 L118 209 L109 177Z M128 177 L126 203 L136 174Z
           M147 172 L139 204 L156 169Z M170 166 L158 198 L179 173Z"/>
  <path fill="#DDFF63" d="M65 98 Q95 86 110 112 Q82 125 65 98Z
           M131 112 Q146 86 176 98 Q160 125 131 112Z"/>
  <path d="M86 94 Q80 107 91 117 Q96 104 86 94Z M154 94 Q160 107 149 117 Q144 104 154 94Z"/>
  <path fill="white" d="M110 125 L130 125 L120 134Z
           M98 133 L14 119 L15 115Z M95 138 L5 144 L5 140Z M96 143 L24 169 L22 165Z
           M142 133 L226 114 L226 118Z M145 138 L235 140 L235 144Z M144 143 L217 164 L216 168Z"/>
  <path fill="none" stroke="white" stroke-width="2.5"
        d="M120 131 L120 142 Q112 151 104 144 M120 142 Q128 151 136 144"/>
  <path fill="#DDFF63" d="M19 54 L23 69 L36 73 L23 77 L19 93 L15 77 L2 73 L15 69Z
           M222 29 L225 40 L235 43 L225 46 L222 58 L219 46 L209 43 L219 40Z"/>
</svg>
"""

schedule = """
09:30   Meet at the print studio
10:00   Cut a linoleum block
11:30   Ink and print a first edition
12:30   Collect tools and clean the press
"""

doc =
  PDF.new(size: {560, 720}, title: "Linocut workshop registration", theme: theme)
  |> PDF.rect(0, 0, 560, 220, fill: :violet)
  |> PDF.svg(305, 10, print, 240, color: :ink)
  |> PDF.text(36, 40, "CANAL PRINT STUDIO", style: :label, color: :white)
  |> PDF.text(32, 111, "Linocut", style: :title)
  |> PDF.text(32, 169, "workshop", style: :title, color: :lime)
  |> PDF.rect(0, 220, 560, 40, fill: :lime)
  |> PDF.text(36, 244, "SATURDAY 12 JUNE", style: :label)
  |> PDF.text(280, 244, "09:30 – 13:00", style: :label, align: :center)
  |> PDF.text(524, 244, "STUDIO 04", style: :label, align: :right)
  |> PDF.text(36, 306, "Your details", style: :heading)
  |> PDF.text(36, 330, "Complete this form and save a copy to bring to the studio.", style: :body)
  |> PDF.text(36, 366, "FULL NAME", style: :label)
  |> PDF.text_field(36, 376, "name", label: "Full name", width: 308, height: 32, size: 13)
  |> PDF.text(364, 366, "BOOKING REFERENCE", style: :label)
  |> PDF.text_field(364, 376, "booking",
    label: "Booking reference",
    value: "CP-1206",
    width: 160,
    height: 32,
    size: 13
  )
  |> PDF.text(36, 438, "EMAIL ADDRESS", style: :label)
  |> PDF.text_field(36, 448, "email", label: "Email address", width: 488, height: 32, size: 13)
  |> PDF.text(36, 529, "Materials", style: :heading)
  |> PDF.checkbox(36, 552, "tools", checked: true, label: "Reserve tools")
  |> PDF.text(64, 565, "Reserve a set of carving tools for me.", style: :body)
  |> PDF.checkbox(36, 586, "paper", label: "Extra paper")
  |> PDF.text(64, 599, "Add five extra sheets of printing paper.", style: :body)
  |> PDF.note(300, 584, "The studio provides three sheets per person.", title: "Paper supply")
  |> PDF.rect(0, 640, 560, 80, fill: :lilac)
  |> PDF.line(0, 640, 560, 640, color: :violet, dash: {5, 5})
  |> PDF.text(36, 671, "ATTACHED FILE   /   schedule.txt", style: :label, color: :violet)
  |> PDF.text(36, 695, "Open the attachments panel for the full workshop timetable.",
    style: :body
  )
  |> PDF.attach_file("schedule.txt", schedule, mime_type: "text/plain")

PDF.write!(List.first(System.argv()) || "forms.pdf", doc)
