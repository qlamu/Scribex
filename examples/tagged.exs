# mix run examples/tagged.exs walk.pdf
alias Scribex, as: PDF

lettering = File.read!(Path.join(__DIR__, "PirataOne-Regular.ttf"))
wine = "#79272A"
ink = "#372719"
gold = "#B38032"
blue = "#25465F"

# Rotate a single illuminated sprig into all four corners of the parchment.
corner = """
<svg viewBox="0 0 94 94" stroke="#674222" stroke-width=".75" stroke-linejoin="round">
  <g fill="none" stroke="#96641D" stroke-width="1.3">
    <path d="M12 82C6 66 8 51 18 42C37 24 12 13 10 29C9 38 21 40 21 31
      M82 12C66 6 51 8 42 18C24 37 13 12 29 10C38 9 40 21 31 21"/>
    <path d="M17 17Q30 30 48 32Q55 33 55 27Q55 21 49 25M17 17Q30 30 32 48Q33 55 27 55Q21 55 25 49"/>
  </g>
  <path fill="#285572" d="M12 65Q1 56 7 39Q14 44 12 56Q16 45 26 44Q25 57 12 65Z
    M65 12Q56 1 39 7Q44 14 56 12Q45 16 44 26Q57 25 65 12Z"/>
  <path fill="#A1362F" d="M11 68Q22 57 25 61Q25 69 11 68Z M68 11Q57 22 61 25Q69 25 68 11Z
    M29 29Q45 28 44 44Q28 45 29 29Z"/>
  <path fill="#E0B552" d="M16 3L29 16L16 29L3 16Z M11 73Q20 78 11 91Q2 78 11 73Z
    M73 11Q78 20 91 11Q78 2 73 11Z M31 31L40 36L41 41L36 40Z"/>
  <path fill="#852426" d="M16 11C24 4 28 16 21 16C28 25 16 27 16 21C8 28 4 16 11 16C4 8 16 5 16 11Z"/>
  <circle cx="16" cy="16" r="3" fill="#F7DC88"/>
  <path fill="none" stroke="#EFCE78" d="M12 63L8 45M12 63L22 48M63 12L45 8M63 12L48 22"/>
</svg>
"""

# Repeated pen strokes keep the trees, reeds and compass in the same vector map.
trees =
  for {x, y, count} <- [
        {18, 35, 5},
        {28, 57, 4},
        {19, 70, 2},
        {117, 109, 3},
        {137, 126, 2},
        {245, 126, 2},
        {316, 179, 5},
        {344, 157, 3},
        {365, 131, 2},
        {374, 111, 1},
        {55, 184, 6}
      ],
      i <- 0..(count - 1),
      into: "" do
    fill = Enum.at(~w(#718052 #A5A36B #596E49), rem(i + x, 3))

    """
    <g transform="translate(#{x + 16 * i} #{y - rem(x * i + y, 9)})">
      <path d="M-8 0L6 -1M-4 2H2M0 0V-12" fill="none"/>
      <path fill="#{fill}" d="M0 -6Q-12 -6 -8 -14Q-9 -19 -5 -20Q0 -30 5 -20Q10 -19 8 -14Q12 -6 0 -6Z"/>
      <path fill="none" d="M0 -6V-17M0 -9L-4 -14M0 -12L4 -16"/>
      <path fill="none" stroke="#D3C577" d="M-6 -15Q-7 -18 -4 -18L-1 -22"/>
    </g>
    """
  end

reeds =
  for {x, y} <- [
        {128, 22},
        {139, 84},
        {161, 94},
        {228, 98},
        {223, 115},
        {218, 26},
        {286, 38},
        {313, 47},
        {285, 90},
        {352, 102},
        {236, 179},
        {262, 170},
        {161, 181}
      ],
      into: "" do
    ~s(<path d="M#{x} #{y}m-9 0h18m-13 -2l-5 -7m8 7l-2 -12m5 12l3 -10m-1 10l5 -5"/>)
  end

rose =
  for angle <- 0..315//45, into: "" do
    length = if rem(angle, 90) == 0, do: 23, else: 15

    """
    <g transform="rotate(#{angle})">
      <path fill="#F7D272" d="M-4 -4L0 -#{length}L4 -4L0 0Z"/>
      <path fill="#{blue}" d="M0 0V-#{length}L4 -4Z"/>
    </g>
    """
  end

map = """
<svg viewBox="0 0 400 190" stroke="#4E412C" stroke-width=".8" stroke-linejoin="round" stroke-linecap="round">
  <rect width="400" height="190" fill="#EFDFB8"/>
  <g fill="#D9D3A0" stroke="none">
    <path d="M0 0H120Q80 13 100 40Q98 62 45 73Q15 70 0 93Z
      M0 190V159Q70 139 144 190Z M400 83Q353 94 330 135Q334 149 258 190H400Z"/>
  </g>
  <path fill="#90B5AC" d="M145 0C178 55 152 58 176 108Q194 147 170 190H210
    C225 147 193 122 210 88C247 39 308 116 400 54V38C327 88 269 28 216 55C174 70 212 20 193 0Z"/>
  <g fill="none" stroke="#486E71" stroke-width=".7">
    <path d="M150 0C183 55 157 58 181 108Q199 147 175 190M205 190C220 147 188 122 206 86
      Q227 55 285 69Q354 87 400 50M397 44C327 91 269 31 216 59C169 78 209 23 188 0"/>
    <path d="M167 2L173 19M183 3L185 13M177 57Q180 80 192 95M189 76L194 82M184 99L189 110
      M196 118Q202 135 199 143M196 164L194 180M184 183L186 177M232 62L249 60M266 61L273 62
      M302 70Q331 76 352 67M323 68H340M365 64L381 58"/>
    <path stroke="#FCF2D4" stroke-width="1.5" d="M177 4L180 15M183 60Q182 70 189 80M194 106L197 115
      M204 154L206 172M183 172L180 183M259 65L279 67M322 76L338 75M359 66L369 63"/>
  </g>
  <g fill="none" stroke="#737342">#{reeds}</g>
  #{trees}
  <g fill="none" stroke="#594432" stroke-width="1.4">
    <path d="M235 15Q241 14 244 20Q246 14 254 13M260 23Q265 22 267 26Q270 21 275 21
      M287 12Q291 11 293 15Q295 10 300 10M127 65Q131 64 135 68Q138 62 143 63"/>
  </g>
  <g transform="translate(354 32)">
    <circle r="17" cx="0" cy="0" fill="#FAE8BD"/>
    <circle r="12" cx="0" cy="0" fill="none"/>
    #{rose}
    <circle r="3" cx="0" cy="0" fill="#{wine}"/>
  </g>
  <!-- A pale outline separates the red route from land and water. -->
  <g fill="none" stroke-linejoin="round">
    <path stroke="#FDF2CF" stroke-width="8" d="M58 139Q96 100 112 58Q128 16 218 41Q241 43 257 73Q271 112 314 119Q245 167 140 151Z"/>
    <path stroke="#9D3229" stroke-width="3.5" d="M58 139Q96 100 112 58Q128 16 218 41Q241 43 257 73Q271 112 314 119Q245 167 140 151Z"/>
  </g>
  <g fill="#EFD3A0" stroke-width="1.3" transform="translate(0 -4)">
    <path d="M151 46V30Q177 13 204 30V46H196Q178 24 159 46Z"/>
    <path d="M148 29Q177 10 207 29L205 33Q177 14 149 33Z"/>
    <path fill="none" stroke-width=".75" d="M156 31V39M162 28V39M168 25V34M175 24V32M182 24V33M188 26V36M195 29V39M201 31V42"/>
  </g>
  <!-- A gatehouse with a swallowtail pennant and a timber hide. -->
  <g transform="translate(58 139)" fill="#E6C588" stroke-width="1.2">
    <path d="M-19 0V-29H19V0H8V-10Q0 -24 -8 -10V0Z"/>
    <path fill="#{wine}" d="M-20 -29L0 -44L20 -29Z"/>
    <path d="M0 -44V-61"/>
    <path fill="#AC3329" d="M0 -61L21 -58L13 -54L20 -50L0 -52Z"/>
    <path d="M-26 0V-39H-22V-35H-18V-39H-14V-35H-10V-39H-7V-30L-10 -26V0Z
      M26 0V-39H22V-35H18V-39H14V-35H10V-39H7V-30L10 -26V0Z"/>
    <path fill="none" d="M-26 -30H-7M26 -30H7M-26 -5H-10M26 -5H10M-26 -12H-21M26 -12H21"/>
    <path d="M-18 -24V-16M18 -24V-16" stroke-width="3"/>
  </g>
  <g transform="translate(314 119)" stroke-width="1.3">
    <path fill="#C79552" d="M-19 -25H19V-7H-19Z"/>
    <path fill="#{blue}" d="M-25 -25L0 -42L25 -25Z"/>
    <path fill="#3C2A20" d="M-15 -21H15V-16H-15Z"/>
    <path fill="none" d="M-16 -7V0M16 -7V0M-9 -7L-4 0M9 -7L4 0M-18 -11H18M0 -25V-12"/>
  </g>
  <g fill="#EABA53" stroke="#{wine}" stroke-width="2">
    <circle cx="58" cy="139" r="5"/>
    <circle cx="178" cy="34" r="5"/>
    <circle cx="314" cy="119" r="5"/>
  </g>
</svg>
"""

finial = """
<svg viewBox="0 0 120 22" fill="#{gold}" stroke="#81521F" stroke-width=".6">
  <path fill="none" d="M1 11H119M23 11Q46 1 57 11Q46 21 23 11M97 11Q74 1 63 11Q74 21 97 11"/>
  <path d="M36 11L48 8L57 11L48 14ZM84 11L72 8L63 11L72 14Z"/>
  <path fill="#{wine}" d="M60 1L66 11L60 21L54 11Z M7 11L11 8L15 11L11 14Z M113 11L109 8L105 11L109 14Z"/>
  <circle cx="60" cy="11" r="2" fill="#F5D672"/>
</svg>
"""

opts = [tagged: true, lang: "en-GB", title: "The marsh loop", size: {480, 600}, margin: 40]

description =
  "From the west gate, head north-east to the footbridge. Turn south-east to the hide and return west along the lower path."

PDF.write_stream!(List.first(System.argv()) || "walk.pdf", opts, fn doc ->
  page =
    doc
    |> PDF.register_font(:blackletter, lettering)
    |> PDF.rect(0, 0, 480, 600,
      fill: {:radial, {240, 280, 65}, {240, 280, 410}, ["#FFF6DB", "#F8EBC9", "#E1C28A"]}
    )
    |> PDF.rect(14, 14, 452, 572, stroke: wine, line_width: 1.4)
    |> PDF.rect(17, 17, 446, 566, stroke: gold, line_width: 2)
    |> PDF.rect(21, 21, 438, 558, stroke: ink, line_width: 0.6)
    |> PDF.svg(180, 548, finial, 120)

  page =
    Enum.reduce([{3, 3, 0}, {397, 3, 90}, {397, 517, 180}, {3, 517, 270}], page, fn {x, y, angle},
                                                                                    p ->
      PDF.transform(p, [rotate: angle, origin: {x + 40, y + 40}], &PDF.svg(&1, x, y, corner, 80))
    end)

  page
  |> PDF.paragraph("FEN PARK   /   WALK 03",
    font: :times_bold,
    color: blue,
    size: 10,
    leading: 12,
    character_spacing: 2.2,
    align: :center
  )
  |> PDF.paragraph("The marsh loop",
    tag: :h1,
    font: :blackletter,
    size: 51,
    leading: 59,
    align: :center,
    color: wine
  )
  |> PDF.paragraph("Allow 45 minutes for this level, 2.4 km circuit.",
    font: :times_italic,
    size: 14,
    leading: 18,
    color: ink,
    align: :center
  )
  |> PDF.space(16)
  |> PDF.flow_block(205, fn p, x, y ->
    p
    |> PDF.rect(x - 3, y - 3, 406, 196, stroke: wine, line_width: 1)
    |> PDF.rect(x - 1.5, y - 1.5, 403, 193, stroke: gold, line_width: 2)
    |> PDF.svg(x, y, map, 400, alt: description)
    |> PDF.rect(x, y, 400, 190, stroke: ink, line_width: 0.6)
  end)
  |> PDF.line(40, 368, 165, 368, color: gold, width: 0.9)
  |> PDF.line(315, 368, 440, 368, color: gold, width: 0.9)
  |> PDF.table(
    [{"Stop", 107}, {"Look for", {:flex, 1}}, {"Distance", 76, :right}],
    [
      ["West gate", "The trailhead by the oak trees", "0 km"],
      ["Footbridge", "Kingfishers over the water", "0.8 km"],
      ["Bird hide", "Herons among the reeds", "1.5 km"],
      ["West gate", "The picnic benches", "2.4 km"]
    ],
    heading:
      {"Along the path",
       tag: :h2, font: :blackletter, size: 25, leading: 38, color: wine, align: :center},
    font: :times,
    header_font: :times_bold,
    color: ink,
    size: 13,
    leading: 17,
    padding: 6.5,
    header_fill: wine,
    border_color: gold,
    border_width: 0.65
  )
end)
