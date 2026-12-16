defmodule Scribex.InternationalizationTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF
  alias Scribex.{Font, Layout, TextLayout}

  @face File.read!(Path.expand("../examples/DejaVuSans-subset.ttf", __DIR__))
  @opts [font: :world, size: 20, direction: :auto]

  defp doc do
    PDF.new(compress: false) |> PDF.register_font(:world, @face)
  end

  defp painted(text, direction \\ :auto) do
    style = Layout.style(doc(), Keyword.put(@opts, :direction, direction))

    Layout.single_line(text, style)
    |> TextLayout.expand()
    |> Enum.map_join(fn {cp, _, _} -> <<Font.display(cp)::utf8>> end)
  end

  test "complete graphemes prefer a single fallback, with no tracking or break inside" do
    opts = [font: :courier, fallback: [:world], size: 20, character_spacing: 4]
    doc = doc()
    assert PDF.measure(doc, "q\u0301", opts) == PDF.measure(doc, "q", font: :world, size: 20)
    assert PDF.measure(doc, "q\u0301A", opts) == 28.7
    assert PDF.measure(doc, "Ā", opts) == PDF.measure(doc, "A", font: :world, size: 20)
    assert_raise ArgumentError, ~r/U\+0100/, fn -> PDF.measure(doc, "Ā") end
    spans = ["q", {"\u0301", font: :times}, "A"]
    assert PDF.measure_paragraph(doc, spans, [width: 13] ++ opts).line_count == 2

    assert PDF.render(PDF.paragraph(doc, spans, opts)) ==
             PDF.render(PDF.paragraph(doc, "q\u0301A", opts))

    pdf = doc |> PDF.text(10, 20, "q\u0301", opts) |> PDF.render()
    refute pdf =~ "/Courier"
    assert pdf =~ "<0301>"

    assert_raise ArgumentError, ~r/grapheme/, fn ->
      PDF.measure_paragraph(doc, "q\u0301", [width: 12] ++ opts)
    end
  end

  test "base direction, nested punctuation, numbers and logical compatibility" do
    assert painted("שלום עולם", :logical) == "שלום עולם"
    assert painted("שלום עולם") == "םלוע םולש"
    assert painted("ABC אבג 12.50") == "ABC 12.50 גבא"
    assert painted("שלום (ABC 123) עולם!") == "!םלוע (ABC 123) םולש"
    assert painted("abc [אב (גד)]") == "abc [(דג) בא]"
    assert painted("12.34 אבג") == "גבא 12.34"
    assert painted("ABC אבג", :rtl) == "גבא ABC"
    assert painted("אבג 123 XYZ", :ltr) == "123 גבא XYZ"
    assert painted("אבג +12.30%") == "12.30%+ גבא"
    assert painted("שלום ١٢٣") == "١٢٣ םולש"
    assert painted("אב\u200E") == "בא"
    assert painted("") == ""

    assert PDF.render(PDF.paragraph(doc(), "אבג", font: :world)) ==
             PDF.render(PDF.paragraph(doc(), "אבג", font: :world, direction: :logical))
  end

  test "Arabic joins in context and lam-alef maps to both source characters" do
    assert painted("ببب") == "\uFE90\uFE92\uFE91"
    assert painted("بتدب") == "ب\uFEAA\uFE98\uFE91"
    assert painted("سلام") == "م\uFEFC\uFEB3"
    assert painted("لا لأ لإ لآ") == "\uFEF5 \uFEF9 \uFEF7 \uFEFB"
    assert painted("بَت") == "\uFE96\uFE91َ"
    doc = doc()

    assert PDF.measure(doc, "سلام", @opts) ==
             PDF.measure(doc, "م\uFEFC\uFEB3", font: :world, size: 20)

    assert PDF.measure(doc, "سلام", fallback: [:world], direction: :rtl) ==
             PDF.measure(doc, "سلام", font: :world, direction: :auto)

    pdf = PDF.render(PDF.paragraph(doc, ["س", "ل", "ام"], @opts))
    assert pdf =~ "<06440627>"
    assert pdf =~ "<0633>"
    refute pdf =~ "<FEFC>"

    assert_raise ArgumentError, ~r/joined sequence/, fn ->
      PDF.measure_paragraph(doc, "ببب", [width: 10] ++ @opts)
    end
  end

  test "wrapping precedes reordering and paragraph direction persists across lines" do
    doc = doc()
    style = Layout.style(doc, @opts)
    width = PDF.measure(doc, "ABC", @opts) + 1
    assert PDF.measure_paragraph(doc, "אבג ABC", [width: width] ++ @opts).line_count == 2
    [first, second] = Layout.lines("אבג ABC", width, style)
    assert first == Layout.single_line("אבג", style)

    assert Enum.map(second, fn {cp, {level, _}, _} -> {cp, level} end) == [
             {?A, 2},
             {?B, 2},
             {?C, 2}
           ]

    assert PDF.measure_paragraph(doc, ["אבג ", {"ABC", underline: true}], [width: width] ++ @opts).line_count ==
             2

    assert PDF.remaining_height(PDF.paragraph(doc, "אבג ABC", [width: width] ++ @opts)) ==
             PDF.remaining_height(doc) - 56
  end

  test "tracking stays between painted glyphs across changes in direction" do
    style = Layout.style(doc(), [character_spacing: 2] ++ @opts)

    for text <- ["אב12גד", "AאבB", "אב ABC ", "A אב 12"] do
      glyphs = text |> Layout.single_line(style) |> TextLayout.expand()
      deltas = Enum.map(glyphs, fn {_, {_, _, natural}, w} -> w - natural end)
      assert deltas == List.duplicate(100, length(glyphs) - 1) ++ [0]
    end
  end

  test "themes, contents, page numbers and cell overrides use the same resolver" do
    opts = [fallback: [:world], direction: :auto]

    doc =
      PDF.new(
        compress: false,
        theme: [styles: [world: opts]],
        table_of_contents: [style: :world],
        page_numbers: [style: :world, format: "صفحة {page}"]
      )
      |> PDF.register_font(:world, @face)

    assert PDF.measure(doc, "مرحبا", style: :world) == PDF.measure(doc, "مرحبا", opts)

    pdf =
      doc
      |> PDF.paragraph("سلام", style: :world, bookmark: true)
      |> PDF.table(
        [{"Title", :auto}, {"City", {:flex, 1}}],
        [[{"مرحبا", direction: :rtl}, "שלום"]],
        style: :world
      )
      |> PDF.render()

    assert pdf =~ "/Count 2"
    assert pdf =~ "<06440627>"
    assert pdf =~ "<0635>"
    assert pdf =~ "<05E9>"
  end

  @tag :tmp_dir
  test "invalid controls, directions and missing forms fail atomically", %{tmp_dir: dir} do
    for direction <- [:right, nil, 1] do
      assert_raise ArgumentError, ~r/direction/, fn ->
        PDF.measure(doc(), "a", direction: direction)
      end

      assert_raise ArgumentError, ~r/direction/, fn ->
        PDF.table(doc(), [{"A", 100}], [[{"a", direction: direction}]])
      end
    end

    for text <- ["a\u202Eb", "\u2067", "س\u200Dلام", "س\u200Cلام"] do
      assert_raise ArgumentError, ~r/control/, fn -> PDF.paragraph(doc(), text, @opts) end
    end

    path = Path.join(dir, "original.pdf")
    File.write!(path, "original")

    assert_raise ArgumentError, ~r/Presentation Forms-B/, fn ->
      PDF.write_stream!(path, fn page ->
        page |> PDF.add_page() |> PDF.paragraph("لا", direction: :rtl)
      end)
    end

    assert File.read!(path) == "original"
  end

  @tag :reader
  @tag :tmp_dir
  test "full and subset output match hand-ordered lines in both writers", %{tmp_dir: dir} do
    opts = [size: {360, 240}, margin: 20]

    paths =
      for subset <- [true, false], mode <- [:buffered, :stream] do
        path = Path.join(dir, "#{mode}-#{subset}.pdf")

        build = fn doc ->
          doc
          |> PDF.register_font(:world, @face, subset: subset)
          |> PDF.text(20, 40, "שלום עולם", @opts)
          |> PDF.text(20, 80, "مرحبا بالعالم", @opts)
          |> PDF.text(20, 120, "سلام", @opts)
          |> PDF.text(20, 160, "שלום (ABC 123) עולם!", @opts)
          |> PDF.text(20, 200, "Αθήνα · Москва", @opts)
          |> PDF.add_page()
          |> PDF.text(20, 40, "םלוע םולש", font: :world, size: 20)
          |> PDF.text(
            20,
            80,
            "\uFEE2\uFEDF\uFE8E\uFECC\uFEDF\uFE8E\uFE91 \uFE8E\uFE92\uFEA3\uFEAE\uFEE3",
            font: :world,
            size: 20
          )
          |> PDF.text(20, 120, "م\uFEFC\uFEB3", font: :world, size: 20)
          |> PDF.text(20, 160, "!םלוע (ABC 123) םולש", font: :world, size: 20)
          |> PDF.text(20, 200, "Αθήνα · Москва", font: :world, size: 20)
          |> PDF.add_page()
          |> PDF.columns(2, fn page ->
            page
            |> PDF.paragraph("Café q\u0301", fallback: [:world])
            |> PDF.next_column()
            |> PDF.paragraph([{"שלום", link: "#cities"}, " 42"], [align: :right] ++ @opts)
          end)
          |> PDF.space(150)
          |> PDF.destination("cities")
          |> PDF.table(
            [{"City", :auto}, {"Gate", {:flex, 1}, :right}],
            Stream.map(["دبي", "ירושלים", "Αθήνα"], &[&1, "B12"]),
            fallback: [:world],
            direction: :auto,
            size: 14
          )
        end

        case mode do
          :buffered -> PDF.write!(path, build.(PDF.new(opts)))
          :stream -> PDF.write_stream!(path, opts, build)
        end

        path
      end

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_internationalization.py") | paths],
        stderr_to_stdout: true
      )

    assert status == 0, String.slice(out, -1800, 1800)
  end
end
