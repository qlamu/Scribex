defmodule SimplePDFTest do
  use ExUnit.Case, async: true
  alias SimplePDF, as: PDF

  defp count(pdf, bytes), do: length(:binary.matches(pdf, bytes))
  defp fixture(name), do: File.read!(Path.join([__DIR__, "fixtures", name <> ".ttf"]))
  defp shown(text), do: "<" <> Base.encode16(text) <> "> Tj"
  defp pages(pdf), do: count(pdf, "/Type /Page ")

  test "legacy text retains A4, 75 columns, 50 lines, accents and explicit page breaks" do
    long = String.duplicate("A", 76)
    pdf = PDF.render(long <> "\r\n" <> "Cafe\u0301\t€")
    assert pdf =~ "/MediaBox [0 0 595.28 841.89]"
    assert pdf =~ "50 785.0 Td"
    assert pdf =~ shown(String.duplicate("A", 75))
    assert pdf =~ shown("A")
    assert pdf =~ shown(<<"Caf", 233, "    ", 128>>)
    assert pages(PDF.render(Enum.join(1..50, "\n"))) == 1
    assert pages(PDF.render(Enum.join(1..51, "\n"))) == 2
    assert pages(PDF.render("\f\f")) == 3
    assert pages(PDF.render("")) == 1
  end

  test "font metrics drive wrapping and alignment, including a long token" do
    d = PDF.new(compress: false)
    assert_in_delta PDF.measure(d, "Wi", size: 10), 11.66, 0.00001
    assert PDF.measure(d, "Wi", font: :courier, size: 10) == 12

    pdf =
      d
      |> PDF.paragraph("ABCDEFGHIJ", font: :courier, size: 10, width: 30)
      |> PDF.text(120, 80, "USD", font: :courier, size: 10, align: :right)
      |> PDF.render()

    assert pdf =~ shown("ABCDE")
    assert pdf =~ shown("FGHIJ")
    assert pdf =~ "102.0 761.89 Td"
    assert_raise ArgumentError, ~r/narrower/, fn -> PDF.paragraph(d, "W", width: 1) end
    assert_raise ArgumentError, ~r/U\+1F680/, fn -> PDF.render("🚀") end
  end

  test "trailing spaces at the wrap boundary do not consume a page, explicit newlines do" do
    render = fn text ->
      PDF.new(size: {32, 30}, margin: 10, compress: false)
      |> PDF.paragraph(text, font: :courier, size: 10, leading: 10)
      |> PDF.render()
    end

    for spaces <- [" ", "     ", "\t"], do: assert(render.("AB" <> spaces) == render.("AB"))
    assert pages(render.("AB \n")) == 2
    assert pages(render.("AB\n\n")) == 3
    assert pages(render.("AB CD")) == 2
  end

  test "flow blocks reserve exactly their height on the current or next page" do
    doc = PDF.new(size: {160, 100}, margin: 10, compress: false)
    doc = PDF.table(doc, [{"ID", 80}], [["42"]], size: 10, leading: 10, padding: 2)

    draw = fn page, x, y ->
      send(self(), {:position, x, y})
      PDF.rect(page, x, y, 15, 20, fill: "#111111")
    end

    exact = PDF.flow_block(doc, 52, draw)
    assert_received {:position, 10, 38}
    assert pages(PDF.render(exact)) == 1
    assert pages(exact |> PDF.paragraph("next") |> PDF.render()) == 2

    moved = PDF.flow_block(doc, 53, draw)
    assert_received {:position, 10, 10}
    assert pages(PDF.render(moved)) == 2
    assert PDF.render(moved) =~ "10 70 15 20 re f"
    assert moved.cursor == 63
    assert_raise ArgumentError, fn -> PDF.flow_block(doc, 81, draw) end
    assert_raise ArgumentError, fn -> PDF.flow_block(doc, 0, draw) end
    refute_received {:position, _, _}

    assert_raise ArgumentError, fn ->
      PDF.flow_block(doc, 20, fn d, _, _ -> PDF.add_page(d) end)
    end
  end

  test "either page region reserves its height across automatic and explicit breaks" do
    for key <- [:header, :footer] do
      draw = fn page, x, y ->
        send(self(), {key, x, y})
        PDF.text(page, x, y + 10, "repeated")
      end

      opts = [{key, {20, draw}}, size: {100, 80}, margin: 10, compress: false]
      top = if key == :header, do: 30, else: 10
      y = if key == :header, do: 10, else: 50

      doc =
        PDF.new(opts)
        |> PDF.paragraph("one\ntwo\nthree", size: 10, leading: 20)
        |> PDF.flow_block(20, fn page, x, y ->
          assert y == top + 20
          PDF.rect(page, x, y, 10, 20)
        end)
        |> PDF.add_page()

      assert doc.cursor == top
      pdf = PDF.render(doc)
      assert pages(pdf) == 3
      assert count(pdf, "/Subtype /Form") == 1
      assert count(pdf, " Do\n") == 3
      assert_received {^key, 10, ^y}
      refute_received {^key, _, _}
    end
  end

  test "page regions require valid drawing callbacks and space for body content" do
    noop = fn page, _, _ -> page end

    for key <- [:header, :footer], invalid <- [{0, noop}, {-1, noop}, {20, & &1}, :invalid] do
      assert_raise ArgumentError, fn -> PDF.new([{key, invalid}]) end
    end

    assert_raise ArgumentError, ~r/body height/, fn ->
      PDF.new(size: {100, 100}, margin: 20, header: {30, noop}, footer: {30, noop})
    end

    assert_raise ArgumentError, ~r/positioned drawing/, fn ->
      PDF.new(footer: {20, fn page, _, _ -> PDF.add_page(page) end}) |> PDF.render()
    end
  end

  test "tall rows continue under repeated headers with no duplicate or missing lines" do
    d = PDF.new(size: {200, 150}, margin: 20, compress: false, page_numbers: true)
    items = Enum.map(1..30, &"entry-#{&1}")
    rows = [["ID", Enum.join(items, "\n")], ["end", "complete"]]

    pdf =
      d
      |> PDF.table([{"Key", 50}, {"Items", 105, :right}], rows, size: 10, leading: 12, padding: 3)
      |> PDF.render()

    assert pages(pdf) > 2
    assert count(pdf, shown("Key")) == pages(pdf)
    assert count(pdf, shown("ID")) == 1
    for s <- items ++ ["end", "complete"], do: assert(count(pdf, shown(s)) == 1)
    for n <- 1..pages(pdf), do: assert(pdf =~ shown("#{n} / #{pages(pdf)}"))
  end

  test "a short row stays together and a table starts with its first row" do
    doc =
      PDF.new(size: {170, 140}, margin: 20, compress: false)
      |> PDF.paragraph("1\n2\n3\n4\n5\n6", size: 10, leading: 13)
      |> PDF.table([{"Head", 110}], [["line1\nline2"]], size: 10, padding: 2)

    pdf = PDF.render(doc)
    [_, page1, page2] = :binary.split(pdf, ">>\nstream\n", [:global])
    refute page1 =~ shown("Head")
    assert page2 =~ shown("Head")
    assert page2 =~ shown("line2")
  end

  test "table rejects short, long and impossible rows before writing" do
    d = PDF.new()

    for cells <- [[], ["a", "b"]] do
      assert_raise ArgumentError, ~r/row 2/, fn ->
        PDF.table(d, [{"Title", 80}], [["ok"], cells])
      end
    end

    assert_raise ArgumentError, ~r/header and a row/, fn ->
      PDF.new(size: {130, 70}, margin: 20) |> PDF.table([{"H", 60}], [["data"]])
    end

    assert_raise ArgumentError, ~r/column widths/, fn -> PDF.table(d, [{"T", 10}], []) end
  end

  test "Unicode metadata is independent of page fonts; literal syntax stays text" do
    pdf =
      PDF.new(title: "Budget 50 € 日本", compress: false)
      |> PDF.text(20, 30, "™ (Š) Ž \\")
      |> PDF.render()

    title = :unicode.characters_to_binary("Budget 50 € 日本", :utf8, {:utf16, :big})
    assert pdf =~ "/Title <FEFF#{Base.encode16(title)}>"
    assert pdf =~ shown(<<153, 32, 40, 138, 41, 32, 142, 32, 92>>)
    assert count(pdf, "/Subtype /Type1") == 1
  end

  @tag :tmp_dir
  test "classic xref offsets point to every object in both writers and compression modes", %{
    tmp_dir: dir
  } do
    build = fn doc ->
      doc |> PDF.paragraph("Page one") |> PDF.add_page() |> PDF.paragraph("Page two")
    end

    for compress <- [false, true], writer <- [:buffered, :stream] do
      pdf =
        case writer do
          :buffered ->
            d = build.(PDF.new(compress: compress))
            pdf = PDF.render(d)
            assert pdf == IO.iodata_to_binary(PDF.to_iodata(d))
            pdf

          :stream ->
            path = Path.join(dir, "stream.pdf")
            assert :ok == PDF.write_stream!(path, [compress: compress], build)
            File.read!(path)
        end

      [_, offset] = Regex.run(~r/startxref\n(\d+)\n%%EOF/, pdf)
      offset = String.to_integer(offset)

      ["xref", range, "0000000000 65535 f " | rest] =
        binary_part(pdf, offset, byte_size(pdf) - offset) |> String.split("\n")

      [0, size] = range |> String.split() |> Enum.map(&String.to_integer/1)

      for {entry, id} <- rest |> Enum.take(size - 1) |> Enum.with_index(1) do
        <<start::binary-size(10), " 00000 n ">> = entry
        header = "#{id} 0 obj\n"
        assert binary_part(pdf, String.to_integer(start), byte_size(header)) == header
      end

      assert pdf =~ "/FlateDecode" == compress
    end
  end

  @tag :tmp_dir
  test "a failed stream keeps the destination intact and cleans up the temporary file", %{
    tmp_dir: dir
  } do
    path = Path.join(dir, "report.pdf")
    File.write!(path, "original")

    assert_raise RuntimeError, "interrupted", fn ->
      PDF.write_stream!(path, fn doc ->
        PDF.add_page(doc)
        raise "interrupted"
      end)
    end

    assert_raise ArgumentError, ~r/reused/, fn ->
      PDF.write_stream!(path, fn doc ->
        PDF.add_page(doc)
        doc
      end)
    end

    assert File.read!(path) == "original"
    assert File.ls!(dir) == ["report.pdf"]
  end

  test "static TrueType with cmap 4 or 12 measures, embeds once and preserves aliases" do
    for name <- ["tiny-bmp", "tiny-unicode"] do
      d = PDF.new(compress: false) |> PDF.register_font(:custom, fixture(name))
      assert PDF.measure(d, "AΑ", font: :custom, size: 10) == 13
      assert_raise ArgumentError, ~r/U\+0042/, fn -> PDF.text(d, 10, 10, "B", font: :custom) end
      d = PDF.text(d, 30, 40, "AΑ", font: :custom)

      pdf =
        if name == "tiny-unicode",
          do: d |> PDF.text(30, 60, "🚀", font: :custom) |> PDF.render(),
          else: PDF.render(d)

      assert count(pdf, "/FontFile2 ") == 1
      assert pdf =~ "<0001> <0041>"
      assert pdf =~ "<0002> <0391>"
      if name == "tiny-unicode", do: assert(pdf =~ "<0003> <D83DDE80>")
    end
  end

  test "choosing a font only for measurement does not embed it" do
    d = PDF.new() |> PDF.register_font(:custom, fixture("tiny-bmp"))
    assert PDF.measure(d, "A", font: :custom, size: 10) == 6.5
    refute PDF.render(d) =~ "/FontFile2"
  end

  test "JPEGs retain their aspect ratio and share one XObject across pages" do
    jpeg = File.read!(Path.join([__DIR__, "fixtures", "swatch.jpg"]))

    pdf =
      PDF.new(compress: false)
      |> PDF.image(20, 30, jpeg, 80)
      |> PDF.add_page()
      |> PDF.image(10, 10, jpeg, 40)
      |> PDF.render()

    assert count(pdf, "/Subtype /Image") == 1
    assert count(pdf, "/Im1 Do") == 2
    assert pdf =~ "80 0 0 40.0 20 771.89 cm"
    assert pdf =~ jpeg
    assert_raise ArgumentError, ~r/JPEG/, fn -> PDF.image(PDF.new(), 0, 0, "oops", 50) end
  end
end
