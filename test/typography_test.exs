defmodule Scribex.TypographyTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF
  alias Scribex.TrueType

  @font File.read!(Path.join(__DIR__, "fixtures/tiny-composite.ttf"))

  defp page, do: PDF.new(size: {200, 200}, margin: 10, compress: false)
  defp doc, do: PDF.register_font(page(), :tiny, @font)

  test "a deterministic subset remaps nested components and preserves shared glyphs" do
    font = TrueType.parse!(@font)
    entries = [{?Á, {1, 5, 650}}, {?Α, {2, 2, 650}}, {?A, {3, 2, 650}}]
    {embedded, mapped} = TrueType.Subset.embed(font, entries)
    assert mapped == [{?Á, {1, 4, 650}}, {?Α, {2, 1, 650}}, {?A, {3, 1, 650}}]
    assert embedded.name =~ ~r/^[A-Z]{6}\+SimplePDFTest-Regular$/
    assert embedded.data == elem(TrueType.Subset.embed(font, Enum.reverse(entries)), 0).data
    subset = TrueType.parse!(embedded.data)
    assert subset.glyph_count == 5
    assert TrueType.glyph(subset, ?Á) == {4, 650}
    assert TrueType.glyph(subset, ?Α) == {1, 650}
    refute TrueType.glyph(subset, ?🚀)

    # Á uses a composite made of the triangle and rectangle, both scaled.
    <<0::32, _::64, inner::32, outer::32, last::32>> = subset.tables["loca"]
    assert last == byte_size(subset.tables["glyf"])
    assert <<1::16>> == binary_part(subset.tables["glyf"], inner + 12, 2)
    assert <<2::16>> == binary_part(subset.tables["glyf"], inner + 22, 2)
    assert <<3::16>> == binary_part(subset.tables["glyf"], outer + 12, 2)

    sum =
      for <<word::32 <- embedded.data>>, reduce: 0 do
        n -> n + word
      end

    assert rem(sum, 0x100000000) == 0xB1B0AFBA
  end

  test "subsetting is the default, with opt-out and no-subsetting license support" do
    render = fn bytes, opts ->
      page()
      |> PDF.register_font(:body, bytes, opts)
      |> PDF.paragraph("A", font: :body)
      |> PDF.render()
    end

    full = render.(@font, subset: false)
    subset = render.(@font, [])
    assert full =~ @font
    refute subset =~ @font
    assert byte_size(subset) < byte_size(full)
    assert subset =~ ~r/\/FontName \/[A-Z]{6}\+/
    assert subset == render.(@font, subset: true)

    <<prefix::binary-size(8), _::16, rest::binary>> = os2 = TrueType.parse!(@font).tables["OS/2"]
    restricted = :binary.replace(@font, os2, <<prefix::binary, 0x0104::16, rest::binary>>)
    assert render.(restricted, subset: true) =~ restricted
    assert_raise ArgumentError, fn -> render.(@font, subset: :sometimes) end
  end

  test "kerning changes measurement, wrapping and aligned drawing without changing font widths" do
    assert PDF.measure(page(), "AV", size: 10) == 13.34
    assert PDF.measure(page(), "AV", kerning: true, size: 10) == 12.64
    assert PDF.measure(page(), "AV", font: :times, kerning: true, size: 10) == 13.09
    assert PDF.measure(page(), "AV", font: :courier, kerning: true, size: 10) == 12
    assert PDF.measure_paragraph(page(), "AV", size: 10, width: 13).line_count == 2
    assert PDF.measure_paragraph(page(), "AV", size: 10, width: 13, kerning: true).line_count == 1
    opts = [font: :tiny, size: 10, kerning: true]
    assert PDF.measure(doc(), "AAÁ", opts) == 18

    pdf =
      doc()
      |> PDF.text(100, 30, "AV", kerning: true, size: 10, align: :right)
      |> PDF.text(20, 50, "AAÁ", opts)
      |> PDF.render()

    assert pdf =~ "87.36 170 Td [<41> 70.0 <56>] TJ"
    assert pdf =~ "20 150 Td [<0001> 50 50.0 <0001> 50.0 <0002>] TJ"
    assert pdf =~ "/W [1 [650 650 ]]"
  end

  test "spacing applies between glyphs across spans and never at line breaks" do
    opts = [font: :courier, size: 10, character_spacing: 2]
    assert PDF.measure(page(), "ABC", opts) == 22
    assert PDF.measure(page(), "", opts) == 0
    assert PDF.measure(page(), "ABC", Keyword.put(opts, :character_spacing, -1)) == 16
    flow = [align: :right, width: 14, leading: 12] ++ opts
    assert PDF.measure_paragraph(page(), "AB CD", flow).line_count == 2
    pdf = page() |> PDF.paragraph(["AB ", {"C", color: "#FF0000"}, "D"], flow) |> PDF.render()
    assert pdf =~ "10.0 180 Td [<41> -66 -66 -68.0 <42>] TJ"
    assert pdf =~ "10.0 168 Td <43> Tj"
    assert pdf =~ "18.0 168 Td <44> Tj"
  end

  test "fallback follows the requested order and reverts to the primary for each scalar" do
    opts = [font: :courier, fallback: [:times, :tiny], size: 10]
    assert PDF.measure(doc(), "AΑ🚀A", opts) == 25
    assert PDF.measure_paragraph(doc(), "AΑ🚀A", [width: 12.5] ++ opts).line_count == 2
    pdf = doc() |> PDF.text(100, 20, "AΑ🚀A", [align: :right] ++ opts) |> PDF.render()
    assert pdf =~ "75.0 180 Td <41>"
    assert pdf =~ "81.0 180 Td <00010002>"
    assert pdf =~ "94.0 180 Td <41>"
    refute pdf =~ "/Times-Roman"
    assert_raise ArgumentError, ~r/U\+03A9/, fn -> PDF.paragraph(doc(), "Ω", opts) end
    refute doc() |> PDF.paragraph("ABC", opts) |> PDF.render() =~ "/FontFile2"
  end

  test "justification stretches interior spaces on soft wraps and sizes links to match" do
    opts = [font: :courier, size: 10, width: 24, align: :justify]
    spans = [{"a b c d", link: "https://example.com"}, "\na b"]
    pdf = page() |> PDF.paragraph(spans, opts) |> PDF.render()
    assert pdf =~ "[<6120> -600.0 <62>] TJ"
    assert pdf =~ "<632064> Tj"
    assert pdf =~ "<612062> Tj"
    assert pdf =~ "/Rect [10 176.0 34.0 190]"
    assert pdf =~ "/Rect [10 162.0 28.0 176.0]"
    refute page() |> PDF.paragraph("a b c\nabcdefgh", opts) |> PDF.render() =~ "] TJ"
  end

  test "script size and baseline affect decorations and wrapping, preserving leading" do
    spans = [
      "H",
      {"2", script: :subscript, underline: true},
      "O",
      {"2", script: :superscript, strikethrough: true}
    ]

    opts = [font: :courier, size: 10, width: 20.4, leading: 12]
    assert PDF.measure_paragraph(page(), spans, opts) == %{line_count: 1, height: 12}
    assert PDF.measure_paragraph(page(), spans, Keyword.put(opts, :width, 20)).line_count == 2
    pdf = page() |> PDF.paragraph(spans, opts) |> PDF.render()
    assert pdf =~ "7.0 Tf 16.0 178.2 Td <32>"
    assert pdf =~ "16.0 177.5 m 20.2 177.5 l S"
    assert pdf =~ "7.0 Tf 26.2 183.0 Td <32>"
    assert pdf =~ "26.2 185.1 m 30.4 185.1 l S"
  end

  test "table widths and generated contents honor fallback fonts" do
    pdf =
      PDF.new(compress: false, table_of_contents: [fallback: [:tiny]])
      |> PDF.register_font(:tiny, @font)
      |> PDF.paragraph("Α", fallback: [:tiny], bookmark: true)
      |> PDF.table(
        [{"Title", :auto}, {"Second", {:flex, 1}}],
        [["🚀", [{"AV", underline: true}]]],
        fallback: [:tiny],
        kerning: true
      )
      |> PDF.render()

    assert pdf =~ "<0391>"
    assert pdf =~ "<D83DDE80>"
    assert pdf =~ "[<41> 70.0 <56>] TJ"
  end

  test "invalid typography options fail early" do
    for opts <- [
          [script: :high],
          [fallback: :tiny],
          [fallback: [:unknown]],
          [kerning: 1],
          [character_spacing: "1"],
          [underline: :yes],
          [strikethrough: nil]
        ] do
      assert_raise ArgumentError, fn -> PDF.text(doc(), 10, 10, "A", opts) end
      assert_raise ArgumentError, fn -> PDF.paragraph(doc(), [{"A", opts}]) end
    end

    assert_raise ArgumentError, fn -> PDF.text(doc(), 10, 10, "A", align: :justify) end
  end

  @tag :reader
  @tag :tmp_dir
  test "full and subset fonts render and extract identically with both writers", %{tmp_dir: dir} do
    opts = [size: {240, 150}, margin: 15]

    paths =
      for subset <- [false, true], mode <- [:buffered, :stream] do
        path = Path.join(dir, "#{mode}-#{subset}.pdf")

        build = fn page ->
          page
          |> PDF.register_font(:tiny, @font, subset: subset)
          |> PDF.paragraph("AAΑ", font: :tiny, kerning: true, size: 28)
          |> PDF.paragraph("Café 🚀", fallback: [:tiny], size: 16)
          |> PDF.add_page()
          |> PDF.paragraph("AÁ", font: :tiny, kerning: true, size: 48)
        end

        case mode do
          :buffered -> PDF.write!(path, build.(PDF.new(opts)))
          :stream -> PDF.write_stream!(path, opts, build)
        end

        path
      end

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_typography.py") | paths],
        stderr_to_stdout: true
      )

    assert status == 0, String.slice(out, -1200, 1200)
  end
end
