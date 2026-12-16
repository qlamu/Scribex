defmodule Scribex.ThemeTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @theme [
    colors: [ink: {0, 0, 0}, accent: "#FF0000", paper: "#FFFFFF"],
    spacing: [small: 2, line: 12, margin: 20],
    styles: [
      label: [extends: :price, color: :ink, underline: false],
      price: [extends: :base, color: :accent, underline: true],
      base: [font: :courier, size: 10, leading: :line, character_spacing: 1]
    ]
  ]

  test "presets are opt-in and unused themes leave output unchanged" do
    plain = PDF.new()
    themed = PDF.new(theme: [styles: [body: [size: 18]]])

    draw = fn doc ->
      doc |> PDF.paragraph("Hello") |> PDF.table([{"A", 80}], [[1]]) |> PDF.render()
    end

    assert draw.(plain) == draw.(themed)
    assert PDF.measure(themed, "A", style: :body) == PDF.measure(plain, "A", size: 18)

    for {name, opts} <- [
          heading: [font: :helvetica_bold, size: 22],
          body: [font: :helvetica, size: 11],
          caption: [font: :helvetica, size: 9, color: "#526473"]
        ] do
      assert PDF.render(PDF.paragraph(plain, "Hello", style: name)) ==
               PDF.render(PDF.paragraph(plain, "Hello", opts))
    end
  end

  test "inherited, local and explicit properties agree across measuring, wrapping and drawing" do
    doc = PDF.new(theme: @theme)
    assert PDF.color(doc, :ink) == {0, 0, 0}
    assert PDF.spacing(doc, :line) == 12
    assert PDF.measure(doc, "ABC", style: :label) == 20
    assert PDF.measure(doc, "ABC", style: :price, character_spacing: 0) == 18

    spans = ["A", {"BC", style: :price, color: :ink, character_spacing: 0}]
    opts = [style: :label, width: 13, leading: 14, color: :accent]
    assert PDF.measure_paragraph(doc, spans, opts) == %{line_count: 2, height: 28}
    drawn = PDF.paragraph(doc, spans, opts)
    assert_in_delta PDF.remaining_height(doc) - PDF.remaining_height(drawn), 28, 1.0e-8

    explicit = [font: :courier, size: 10, character_spacing: 1, color: "#FF0000"]

    manual =
      doc
      |> PDF.paragraph(
        ["A", {"BC", underline: true, color: "#000000", character_spacing: 0}],
        [width: 13, leading: 14] ++ explicit
      )
      |> PDF.text(20, 90, "ABC", explicit)

    assert PDF.render(PDF.text(drawn, 20, 90, "ABC", style: :label, color: :accent)) ==
             PDF.render(manual)
  end

  test "a theme can refer to fonts registered after construction" do
    doc = PDF.new(theme: [styles: [custom: [extends: :body, fallback: [:tiny]]]])

    assert_raise ArgumentError, ~r/unknown font :tiny/, fn ->
      PDF.measure(doc, "Α", style: :custom)
    end

    doc =
      PDF.register_font(doc, :tiny, File.read!(Path.join(__DIR__, "fixtures/tiny-composite.ttf")))

    assert PDF.measure(doc, "Α", style: :custom) == PDF.measure(doc, "Α", font: :tiny)
    assert PDF.render(PDF.paragraph(doc, "Α", style: :custom)) =~ "/FontFile2"
  end

  test "named colors and spacing apply to geometry, gradients, columns and continuation pages" do
    build = fn margin, gap, red, black ->
      PDF.new(size: {120, 80}, theme: @theme, margin: margin)
      |> PDF.space(36)
      |> PDF.ensure_space(gap)
      |> PDF.flow_block(gap, fn page, x, y ->
        page
        |> PDF.line(x, y, x + 50, y, color: red)
        |> PDF.rect(x, y, 20, 10, fill: {:linear, {0, 0}, {20, 10}, [red, black]}, stroke: black)
      end)
      |> PDF.add_page(margin: {margin, gap})
      |> PDF.columns(2, [gap: gap], fn col ->
        assert PDF.content_width(col) == 34
        col |> PDF.space(gap) |> PDF.paragraph("ABC", leading: gap, keep_with_next: gap)
      end)
      |> PDF.render()
    end

    assert build.(:margin, :line, :accent, :ink) == build.(20, 12, "#FF0000", "#000000")
  end

  @tag :tmp_dir
  test "both writers match explicit table layout across breaks and consume rows once", %{
    tmp_dir: dir
  } do
    for mode <- [:stream, :buffered] do
      write = fn name, style, span, heading, pad, red, white ->
        path = Path.join(dir, "#{mode}-#{name}.pdf")

        opts = [
          theme: @theme,
          margin: :margin,
          size: {200, 120},
          compress: false,
          page_numbers: [style: :caption, color: red],
          header: {12, fn page, x, y -> PDF.text(page, x, y + 9, "Bill", style: :caption) end}
        ]

        build = fn doc ->
          rows =
            Stream.map(1..9, fn i ->
              send(self(), {:row, i})
              [{["Item ", {to_string(i), span}], padding: pad, background: white}, i]
            end)

          PDF.table(
            doc,
            [{"Label", :auto}, {"Qty", {:flex, 1}, :right}],
            rows,
            [
              heading: {"Orders", heading},
              padding: pad,
              header_fill: red,
              striped: {white, red},
              border_color: red,
              footer: ["Total", 45],
              footer_fill: white
            ] ++ style
          )
        end

        case mode do
          :stream -> PDF.write_stream!(path, opts, build)
          :buffered -> PDF.write!(path, build.(PDF.new(opts)))
        end

        for i <- 1..9, do: assert_received({:row, ^i})
        refute_received {:row, _}
        File.read!(path)
      end

      themed =
        write.("theme", [style: :label], [style: :price], [style: :base], :small, :accent, :paper)

      base = [font: :courier, size: 10, leading: 12, character_spacing: 1]

      explicit =
        write.(
          "explicit",
          [color: "#000000"] ++ base,
          [color: "#FF0000", underline: true],
          base,
          2,
          "#FF0000",
          "#FFFFFF"
        )

      assert themed == explicit
      assert length(:binary.matches(themed, "/Type /Page ")) > 1
    end
  end

  test "contents and page numbers apply supported properties before explicit options" do
    build = fn numbers, contents ->
      PDF.new(theme: @theme, page_numbers: numbers, table_of_contents: contents)
      |> PDF.paragraph("Orders", bookmark: true)
      |> PDF.render()
    end

    assert build.([style: :label, size: 9], style: :price, indent: :small) ==
             build.([font: :courier, size: 9, color: "#000000"],
               font: :courier,
               size: 10,
               leading: 12,
               color: "#FF0000",
               indent: 2
             )
  end

  @tag :tmp_dir
  test "a missing name late in a stream leaves the destination intact", %{tmp_dir: dir} do
    path = Path.join(dir, "invoice.pdf")
    File.write!(path, "original")

    assert_raise ArgumentError, ~r/text style :missing/, fn ->
      PDF.write_stream!(path, [theme: @theme], fn doc ->
        doc
        |> PDF.paragraph("Orders", style: :label)
        |> PDF.add_page()
        |> PDF.paragraph("Late", style: :missing)
      end)
    end

    assert File.read!(path) == "original"
  end

  test "bad definitions, unknown references and inheritance cycles fail clearly" do
    for theme <- [
          :bad,
          [unknown: []],
          [colors: [bad: "#GGGGGG"]],
          [spacing: [gap: -1]],
          [styles: [bad: :body]],
          [styles: [a: [], a: []]],
          [styles: [bad: [width: 5]]]
        ] do
      assert_raise ArgumentError, fn -> PDF.new(theme: theme) end
    end

    for {styles, error} <- [
          {[a: [extends: :missing]], ~r/text style :missing/},
          {[a: [color: :missing]], ~r/color :missing/},
          {[a: [leading: :missing]], ~r/spacing :missing/},
          {[a: [extends: :a]], ~r/cycle.*:a -> :a/},
          {[a: [extends: :b], b: [extends: :a]], ~r/cycle.*(:a -> :b -> :a|:b -> :a -> :b)/}
        ] do
      assert_raise ArgumentError, error, fn -> PDF.new(theme: [styles: styles]) end
    end

    doc = PDF.new(theme: @theme)
    assert_raise ArgumentError, ~r/spacing :missing/, fn -> PDF.space(doc, :missing) end

    assert_raise ArgumentError, ~r/color :missing/, fn ->
      PDF.circle(doc, 20, 20, 4, fill: :missing)
    end

    assert_raise ArgumentError, ~r/text style :missing/, fn ->
      PDF.measure(doc, "x", style: :missing)
    end

    assert_raise ArgumentError, ~r/text style :missing/, fn ->
      PDF.paragraph(doc, [{"x", style: :missing}])
    end
  end
end
