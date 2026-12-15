# mix run website/samples/journal.exs journal.pdf
alias Scribex, as: PDF
[path] = System.argv()

# Each pine is a single reusable vector drawing, scaled to its place on the slope.
pine = fn canvas ->
  Enum.reduce(0..5, canvas, fn i, tree ->
    y = i * 11
    r = 4 + i * 2.8

    PDF.polygon(tree, [{18, y}, {18 + r, y + 22}, {18, y + 16}, {18 - r, y + 22}],
      fill: "#142F36"
    )
  end)
  |> PDF.rect(17, 15, 2, 69, fill: "#142F36")
end

ink = "#142F36"
paper = "#FFF4DD"
sky = {:linear, {0, 0}, {0, 305}, ["#FCEED1", "#FFE7C0", "#FBA777"]}

cover =
  PDF.new(size: {420, 560}, margin: 32, title: "Alpine Journal", author: "North Ridge")
  |> PDF.register_component(:pine, {36, 84}, pine)
  |> PDF.bookmark("Alpine Journal")
  |> PDF.rect(0, 0, 420, 560, fill: sky)
  |> PDF.text(26, 34, "NORTH RIDGE",
    font: :helvetica_bold,
    size: 10,
    character_spacing: 2,
    color: ink
  )
  |> PDF.text(393, 34, "VOL. 01    /    2026",
    align: :right,
    font: :courier,
    size: 11,
    color: ink
  )
  |> PDF.line(26, 46, 394, 46, color: ink, width: 0.8)
  |> PDF.circle(338, 199, 61, fill: "#F05731")
  |> PDF.text(22, 126, "Alpine", font: :times, size: 96, character_spacing: -4, color: ink)
  |> PDF.text(22, 201, "Journal",
    font: :times_italic,
    size: 90,
    character_spacing: -4,
    color: ink
  )

# Small irregularities along each ridge keep the silhouette sharp at print size.
ridge = fn page, points, color ->
  line =
    for [{x, y}, {x2, y2}] <- Enum.chunk_every(points, 2, 1, :discard),
        i <- x..(x2 - 1) do
      {i, y + (i - x) * (y2 - y) / (x2 - x) + 1.3 * :math.sin(i * 5) + 0.9 * :math.sin(i / 2)}
    end

  PDF.polygon(page, line ++ [{420, 560}, {0, 560}], fill: color)
end

cover =
  cover
  |> ridge.(
    [
      {0, 244},
      {45, 268},
      {93, 239},
      {143, 280},
      {199, 242},
      {216, 251},
      {249, 218},
      {288, 249},
      {351, 203},
      {408, 259},
      {420, 243}
    ],
    "#DE8163"
  )
  |> ridge.(
    [
      {0, 269},
      {74, 311},
      {143, 254},
      {171, 269},
      {198, 249},
      {223, 270},
      {264, 235},
      {294, 260},
      {349, 226},
      {388, 271},
      {420, 249}
    ],
    "#AD6158"
  )
  |> ridge.(
    [
      {0, 294},
      {49, 268},
      {98, 290},
      {162, 224},
      {198, 266},
      {218, 261},
      {259, 308},
      {289, 290},
      {333, 302},
      {420, 254}
    ],
    "#486572"
  )
  |> PDF.polygon(
    [
      {100, 289},
      {162, 224},
      {198, 266},
      {172, 251},
      {184, 274},
      {161, 256},
      {149, 276},
      {150, 252},
      {131, 275},
      {137, 260}
    ],
    fill: paper
  )
  |> PDF.polygon([{162, 224}, {178, 278}, {245, 326}, {205, 326}], fill: "#274C5C")
  |> ridge.(
    [
      {0, 249},
      {33, 277},
      {54, 274},
      {129, 321},
      {173, 325},
      {249, 357},
      {315, 297},
      {340, 303},
      {420, 253}
    ],
    "#2E5960"
  )
  |> ridge.(
    [{0, 304}, {88, 328}, {148, 365}, {243, 371}, {298, 344}, {345, 330}, {420, 292}],
    "#1B424C"
  )
  |> PDF.rect(0, 364, 420, 196,
    fill: {:linear, {0, 364}, {0, 540}, ["#FAD4A5", "#74ABAA", "#236070"]}
  )

cover =
  Enum.reduce(1..120, cover, fn n, page ->
    x = rem(n * 97, 410)
    y = 365 + rem(n * 29, 100)
    PDF.line(page, x, y, x + 3 + rem(n * 13, 49), y, color: paper, opacity: 0.45, width: 0.8)
  end)
  |> PDF.polygon([{0, 315}, {210, 461}, {292, 459}, {420, 367}, {420, 560}, {0, 560}], fill: ink)

cover =
  Enum.reduce(0..60, cover, fn n, page ->
    x = n * 7
    slope = if x < 240, do: 315 + x * 0.69, else: 367 + (420 - x) * 0.72
    height = (0.25 + abs(x - 240) / 230) * (24 + rem(n * 37 + n * n, 97))

    PDF.component(page, x - height * 3 / 14, min(474, slope + 14) - height, :pine,
      width: height * 3 / 7
    )
  end)

doc =
  cover
  |> PDF.text(26, 529, "A FIELD GUIDE TO THE ALPS",
    font: :helvetica_bold,
    size: 10,
    character_spacing: 1.3,
    color: paper
  )
  |> PDF.text(394, 529, "46° N   07° E", font: :courier, align: :right, size: 11, color: paper)
  |> PDF.add_page()
  |> PDF.paragraph("NORTH RIDGE     /     FIELD NOTES",
    font: :helvetica_bold,
    size: 9,
    character_spacing: 1,
    color: "#A33722"
  )
  |> PDF.space(84)
  |> PDF.paragraph("Above the lake", bookmark: true, font: :times_italic, size: 42, color: ink)
  |> PDF.columns(2,
    gap: 20,
    do: fn column ->
      column
      |> PDF.paragraph(
        "We reached the lake just before the sun cleared the ridge. Every peak had a twin in the water. A single fish broke the surface, and the mountains dissolved into circles.",
        size: 13,
        leading: 19,
        font: :times
      )
      |> PDF.next_column()
      |> PDF.paragraph(
        "On the far shore, the last of the morning mist lifted through the pines. We folded the map, sat down on a flat stone and watched the mountains take shape again.",
        size: 13,
        leading: 19,
        font: :times
      )
    end
  )
  |> PDF.line(32, 500, 388, 500, color: ink)
  |> PDF.text(388, 521, "02", align: :right, font: :courier)

PDF.write!(path, doc)
