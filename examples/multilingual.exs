# mix run examples/multilingual.exs departures.pdf
alias Scribex, as: PDF

# The example font is a limited subset. See DejaVuSans-LICENSE.txt.
font = File.read!(Path.join(__DIR__, "DejaVuSans-subset.ttf"))

theme = [
  colors: [
    night: "#0C1322",
    panel: "#172438",
    alternate: "#121E31",
    amber: "#FFCE38",
    ice: "#94DAFF",
    white: "#FAFBFF"
  ],
  styles: [
    label: [font: :courier_bold, size: 12, character_spacing: 0.6, color: :ice],
    board: [
      font: :helvetica,
      fallback: [:world],
      direction: :auto,
      size: 17,
      leading: 25,
      color: :white
    ],
    message: [extends: :board, font: :world, size: 15, align: :right]
  ]
]

plane = """
<svg viewBox="0 0 48 48" fill="currentColor">
  <path d="M4 23 L8 22 L14 27 L22 24 L12 8 L17 7 L33 20
           L41 17 Q48 16 45 21 L13 34 Z M4 39 H44 V42 H4 Z"/>
</svg>
"""

# Keep the strings in reading order. Direction and alignment are independent.
flights = [
  {"18:10", "Cairo", "القاهرة", "NX 210", "A12"},
  {"18:25", "Athens", "Αθήνα", "NX 304", "B04"},
  {"18:40", "Tel Aviv", "תל אביב", "NX 182", "A08"},
  {"18:55", "Sofia", "София", "NX 415", "C21"},
  {"19:05", "Dubai", "دبي", "NX 682", "B09"},
  {"19:20", "Munich", "München", "NX 547", "C16"},
  {"19:35", "Belgrade", "Београд", "NX 390", "B17"},
  {"19:50", "Beirut", "بيروت", "NX 258", "A03"}
]

columns = [
  {"Time", 88},
  {"To", 110},
  {"Local name", {:flex, 1}, :right},
  {"Flight", 105, :right},
  {"Gate", 80, :center}
]

rows =
  for {time, city, local, flight, gate} <- flights do
    [
      [{time, font: :courier_bold, color: :amber}],
      city,
      local,
      [{flight, font: :courier, color: :ice}],
      {[{gate, font: :courier_bold, color: :night}], background: :amber}
    ]
  end

doc =
  PDF.new(size: {600, 720}, margin: 32, title: "Departures", theme: theme)
  |> PDF.register_font(:world, font)
  |> PDF.rect(0, 0, 600, 720, fill: :night)
  |> PDF.rect(32, 36, 52, 52, fill: :amber)
  |> PDF.svg(37, 40, plane, 42, color: :night)
  |> PDF.text(99, 76, "Departures", font: :helvetica_bold, size: 40, color: :white)
  |> PDF.text(568, 52, "TERMINAL 02", style: :label, align: :right)
  |> PDF.text(568, 84, "17:45", font: :courier_bold, size: 30, align: :right, color: :amber)
  |> PDF.space(84)
  |> PDF.table(columns, rows,
    style: :board,
    header_fill: :night,
    padding: 11,
    border_color: :night,
    border_width: 2,
    striped: {:panel, :alternate}
  )
  |> PDF.line(32, 567, 568, 567, color: :ice)
  |> PDF.text(32, 600, "NOW BOARDING", style: :label, color: :amber)
  |> PDF.text(32, 643, "Cairo", font: :helvetica_bold, size: 32, color: :white)
  |> PDF.text(32, 674, "NX 210", style: :label)
  |> PDF.text(568, 639, "رحلة NX 210 إلى القاهرة", style: :message)
  |> PDF.text(568, 674, "الصعود من البوابة A12", style: :message, color: :amber)

PDF.write!(List.first(System.argv()) || "departures.pdf", doc)
