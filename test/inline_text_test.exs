defmodule Scribex.InlineTextTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  test "adjacent plain spans preserve Unicode normalization, whitespace, and page breaks" do
    doc = PDF.new(compress: false)

    for spans <- [
          [],
          ["", {"", []}],
          ["Caf", "e", "", "\u0301", "\r", "\n", "Total", "\t", "5 €", "\f", "\f", "end", "\n"],
          ["A", "B", "   "]
        ] do
      text =
        Enum.map_join(spans, fn
          {s, _} -> s
          s -> s
        end)

      opts = [font: :courier, size: 10, width: 36, align: :center]

      assert PDF.render(PDF.paragraph(doc, spans, opts)) ==
               PDF.render(PDF.paragraph(doc, text, opts))
    end
  end

  test "a style boundary within a grapheme uses the font of the first scalar" do
    doc = PDF.new(compress: false)
    accent = [font: :times_italic, color: "#FF0000"]
    following = [font: :courier, color: "#0000FF"]
    text = [{"e", accent}, {"\u0301x", following}]
    equivalent = [{"é", accent}, {"x", following}]
    assert PDF.render(PDF.paragraph(doc, text)) == PDF.render(PDF.paragraph(doc, equivalent))
  end

  test "wrapping uses each font's advances and aligns the complete line" do
    doc = PDF.new(size: {160, 120}, margin: 10, compress: false)
    spans = ["ab", {"WW", font: :helvetica}, "x"]
    opts = [font: :courier, size: 10, leading: 12, width: 30]

    for {align, [a, b, c, d]} <- [
          {:center, ["14.28", "26.28", "17.28", "26.72"]},
          {:right, ["18.56", "30.56", "24.56", "34.0"]}
        ] do
      pdf = doc |> PDF.paragraph(spans, [{:align, align} | opts]) |> PDF.render()
      assert pdf =~ "#{a} 100 Td <6162>"
      assert pdf =~ "#{b} 100 Td <57>"
      assert pdf =~ "#{c} 88 Td <57>"
      assert pdf =~ "#{d} 88 Td <78>"
    end
  end

  test "a word crossing styles moves together at the preceding space" do
    doc = PDF.new(size: {100, 100}, margin: 10, compress: false)

    pdf =
      doc
      |> PDF.paragraph(["A ", {"BC", color: "#FF0000"}, "D"],
        font: :courier,
        size: 10,
        leading: 12,
        width: 24
      )
      |> PDF.render()

    assert pdf =~ "10 80 Td <41>"
    assert pdf =~ "10 68 Td <4243>"
    assert pdf =~ "22.0 68 Td <44>"
  end

  test "registered fonts support inline spans and unused fonts stay out of resources" do
    font = File.read!(Path.join(__DIR__, "fixtures/tiny-unicode.ttf"))
    doc = PDF.new(compress: false) |> PDF.register_font(:custom, font)
    pdf = doc |> PDF.paragraph(["Latin ", {"Α🚀", font: :custom}]) |> PDF.render()
    assert pdf =~ "/FontFile2"
    assert pdf =~ "<0391>"
    assert pdf =~ "<D83DDE80>"
    refute PDF.render(PDF.paragraph(doc, ["Latin", {"", font: :custom}])) =~ "/FontFile2"
  end

  test "invalid spans and unsupported overrides raise at paragraph placement" do
    for spans <- [
          [42],
          [{:bad, []}],
          [{"s", [:font]}],
          [{"s", size: 12}],
          [{"s", align: :right}],
          [{"s", font: :unknown}],
          [{"s", color: :red}],
          [{"s", link: "relative/path"}],
          [{"s", link: 42}],
          [<<255>>]
        ] do
      assert_raise ArgumentError, fn -> PDF.paragraph(PDF.new(), spans) end
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers keep text, font, and color through a wrap and page break", %{tmp_dir: dir} do
    opts = [size: {68, 40}, margin: 10]

    build = fn doc ->
      PDF.paragraph(
        doc,
        [
          "ID:",
          {"ABCDEFGHIJKLMNO",
           font: :courier_bold, color: "#FF0000", link: "https://example.org/id"},
          " due"
        ],
        font: :courier,
        color: "#000000",
        size: 10,
        leading: 10
      )
    end

    buffered = Path.join(dir, "buffered.pdf")
    streamed = Path.join(dir, "streamed.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(streamed, opts, build)

    {output, status} =
      System.cmd(
        "python3",
        [Path.join(__DIR__, "read_inline_text.py"), buffered, streamed],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end
end
