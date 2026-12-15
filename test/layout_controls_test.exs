defmodule Scribex.LayoutControlsTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  defp page do
    noop = fn page, _, _ -> page end
    PDF.new(size: {140, 100}, margin: 10, header: {10, noop}, footer: {10, noop}, compress: false)
  end

  @style [font: :courier, size: 10, leading: 10, width: 30]

  test "measuring spans, empty lines and long words uses actual wrapping and no resources" do
    font = File.read!(Path.join(__DIR__, "fixtures/tiny-unicode.ttf"))
    doc = PDF.register_font(page(), :custom, font)

    for {text, count} <- [
          {"", 1},
          {"AB CD   ", 1},
          {"abcdef\n\nx", 4},
          {["ABCD", {"Α", font: :custom}], 2},
          {["ab", {"WW", font: :helvetica}, "x"], 2}
        ] do
      expected = %{line_count: count, height: count * 10}
      assert PDF.measure_paragraph(doc, text, @style) == expected
      assert PDF.remaining_height(PDF.paragraph(doc, text, @style)) == 60 - expected.height
    end

    assert PDF.measure_paragraph(doc, "a\fb", @style) == %{line_count: 2, height: 20}
    refute PDF.render(doc) =~ "/FontFile2"
  end

  test "spacing and minimum room respect both reserved regions" do
    doc = page() |> PDF.space(45)
    assert PDF.content_width(doc) == 120
    assert PDF.remaining_height(doc) == 15
    assert PDF.ensure_space(doc, 15) == doc
    assert PDF.remaining_height(PDF.ensure_space(doc, 16)) == 60
    assert PDF.remaining_height(PDF.space(doc, 16)) == 44
    assert PDF.remaining_height(PDF.space(doc, 15)) == 0

    for height <- [-1, 61, :invalid] do
      assert_raise ArgumentError, fn -> PDF.space(doc, height) end
    end
  end

  test "minimum lines, headings and whole paragraphs move only when required" do
    doc = page() |> PDF.space(30)

    for {opts, remaining, pages} <- [
          {[], 50, 1},
          {[widows: 2], 40, 1},
          {[orphans: 4], 20, 1},
          {[keep_together: true], 20, 1}
        ] do
      result = PDF.paragraph(doc, "a\nb\nc\nd", opts ++ @style)
      assert PDF.remaining_height(result) == remaining
      assert length(result.finished) == pages
    end

    exact = PDF.paragraph(doc, "title", [keep_with_next: 20] ++ @style)
    assert PDF.remaining_height(exact) == 20
    assert exact.finished == []
    moved = PDF.paragraph(doc, "title", [keep_with_next: 21] ++ @style)
    assert PDF.remaining_height(moved) == 50
    assert length(moved.finished) == 1
    broken = PDF.paragraph(doc, "a\fb", [keep_with_next: 21] ++ @style)
    assert length(broken.finished) == 1
    assert_raise ArgumentError, fn -> PDF.paragraph(doc, "a\fb", keep_together: true) end

    for opts <- [[widows: 0], [orphans: 1.5], [keep_with_next: -1], [keep_together: :yes]] do
      assert_raise ArgumentError, fn -> PDF.paragraph(doc, "a", opts) end
    end
  end

  test "a group runs once, moves as one unit and preserves links and positioned graphics" do
    group = fn doc ->
      send(self(), :built)

      doc
      |> PDF.paragraph([{"see", link: "https://example.org"}], @style)
      |> PDF.flow_block(20, fn page, x, y -> PDF.rect(page, x, y, 15, 20, fill: "#336633") end)
      |> PDF.paragraph("end", @style)
    end

    for {used, left, pages, top} <- [{20, 0, 0, 60}, {21, 20, 1, 80}] do
      doc = page() |> PDF.space(used) |> PDF.keep_together(group)
      assert_received :built
      refute_received :built
      assert length(doc.finished) == pages
      assert PDF.remaining_height(doc) == left
      assert doc.links == [{"https://example.org", [10, top - 10, 28, top]}]
      assert PDF.render(doc) =~ "10 50 15 20 re f"
    end
  end

  @tag :tmp_dir
  test "an impossible group leaves a streaming destination intact", %{tmp_dir: dir} do
    path = Path.join(dir, "existing.pdf")
    File.write!(path, "original")

    assert_raise ArgumentError, ~r/keep_together/, fn ->
      PDF.write_stream!(path, fn doc ->
        PDF.keep_together(doc, fn group ->
          group |> PDF.space(PDF.remaining_height(group)) |> PDF.paragraph("extra")
        end)
      end)
    end

    assert File.read!(path) == "original"
    assert_raise ArgumentError, fn -> PDF.keep_together(page(), &PDF.add_page/1) end
    assert_raise ArgumentError, fn -> PDF.keep_together(page(), fn _ -> page() end) end
  end
end
