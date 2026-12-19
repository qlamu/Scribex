defmodule Scribex.OpenTypeTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF
  alias Scribex.{Layout, TextLayout, TrueType}

  @arabic File.read!(Path.expand("../examples/NotoSansArabic-subset.ttf", __DIR__))
  @devanagari File.read!(Path.expand("../examples/NotoSansDevanagari-subset.ttf", __DIR__))
  @opts [direction: :auto, size: 20, fallback: [:ar, :hi]]

  defp fonts(doc, subset \\ true) do
    doc
    |> PDF.register_font(:ar, @arabic, shaping: :opentype, subset: subset)
    |> PDF.register_font(:hi, @devanagari, shaping: :opentype, subset: subset)
  end

  test "glyph selection, offsets, advances and exact wrap boundaries agree with HarfBuzz" do
    doc = fonts(PDF.new())
    style = Layout.style(doc, @opts)

    for line <- File.stream!(Path.join(__DIR__, "fixtures/opentype.tsv")) do
      [_, text | columns] = line |> String.trim() |> String.split("\t")

      expected =
        for column <- columns, do: column |> String.split(",") |> Enum.map(&String.to_integer/1)

      width = Enum.sum(for [_, w, _, _] <- expected, do: w) * 20 / 1000

      actual = Layout.single_line(text, style) |> TextLayout.expand()

      assert Enum.map(actual, fn {{:ot, gid, _, x, y}, _, w} -> [gid, w, x, y] end) == expected,
             text

      assert_in_delta PDF.measure(doc, text, @opts), width, 0.00001
      pair = text <> " " <> text
      limit = 2 * width + PDF.measure(doc, " ", @opts)
      assert PDF.measure_paragraph(doc, pair, [width: limit] ++ @opts).line_count == 1
      assert PDF.measure_paragraph(doc, pair, [width: limit - 0.01] ++ @opts).line_count == 2
    end
  end

  test "opt-in preserves logical layout and fallback priority" do
    doc = fonts(PDF.new()) |> PDF.register_font(:raw, @devanagari)
    raw = PDF.measure(doc, "क्ष", font: :raw)
    assert raw == PDF.measure(doc, "क्ष", font: :hi)
    assert raw == PDF.measure(doc, "क्ष", font: :raw, fallback: [:hi], direction: :auto)
    refute raw == PDF.measure(doc, "क्ष", font: :hi, direction: :auto)
    assert PDF.measure(doc, "क्षि", [character_spacing: 4] ++ @opts) == 19.42
    assert_in_delta PDF.measure(doc, "क्षि", [script: :superscript] ++ @opts), 19.42 * 0.7, 0.00001

    assert_raise ArgumentError, ~r/grapheme/, fn ->
      PDF.measure_paragraph(doc, "क्षि", [width: 19.41] ++ @opts)
    end
  end

  test "unsupported fonts, malformed tables and oversized clusters fail with actionable errors" do
    assert_raise ArgumentError, ~r/shaping/, fn ->
      PDF.register_font(PDF.new(), :bad, @arabic, shaping: true)
    end

    assert_raise ArgumentError, ~r/GSUB/, fn ->
      PDF.register_font(PDF.new(), :bad, File.read!("examples/DejaVuSans-subset.ttf"),
        shaping: :opentype
      )
    end

    for table <- [<<1>>, <<1::16, 0::16, 10::16, 10::16, 10::16, 65_535::16>>] do
      assert_raise ArgumentError, ~r/OpenType/, fn ->
        TrueType.OpenType.parse(%{"GSUB" => table})
      end
    end

    assert_raise ArgumentError, ~r/syllable/, fn ->
      PDF.measure(fonts(PDF.new()), String.duplicate("क्", 17) <> "ष", @opts)
    end
  end

  test "layout offsets must point inside the GSUB or GPOS table" do
    tables = TrueType.parse!(@arabic).tables

    for tag <- ["GSUB", "GPOS"], index <- [4, 6, 8], offset <- [0, byte_size(tables[tag])] do
      <<prefix::binary-size(^index), _::16, tail::binary>> = tables[tag]
      bad = :binary.replace(@arabic, tables[tag], <<prefix::binary, offset::16, tail::binary>>)

      assert_raise ArgumentError, ~r/OpenType layout table/, fn ->
        PDF.register_font(PDF.new(), :bad, bad, shaping: :opentype)
      end
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "full and subset outlines, extraction, wrapping and page breaks in both writers", %{
    tmp_dir: dir
  } do
    opts = [size: {320, 180}, margin: 20]

    paths =
      for subset <- [false, true], writer <- [:buffered, :stream] do
        path = Path.join(dir, "#{writer}-#{subset}.pdf")

        build = fn doc ->
          doc
          |> fonts(subset)
          |> PDF.paragraph("بِتَ سَلَام مُحَمَّد كِتَاب", [font: :ar] ++ @opts)
          |> PDF.paragraph("क्षि शक्ति हिन्दी नमस्ते कर्म", [font: :hi] ++ @opts)
          |> PDF.space(56)
          |> PDF.paragraph(["क्षि ", {"शक्ति", color: "#125588"}], [width: 45] ++ @opts)
          |> PDF.table([{"Sample", 200}], [["بَب"], ["क्"]], [padding: 2] ++ @opts)
        end

        case writer do
          :buffered -> PDF.write!(path, build.(PDF.new(opts)))
          :stream -> PDF.write_stream!(path, opts, build)
        end

        path
      end

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_open_type.py") | paths],
        stderr_to_stdout: true
      )

    assert status == 0, out
  end
end
