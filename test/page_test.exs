defmodule Scribex.PageTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  defp region(height, text) do
    {height,
     fn page, x, y ->
       send(self(), {text, PDF.page_size(page), PDF.content_width(page), x, y})
       PDF.text(page, x, y + 9, text, size: 9)
     end}
  end

  test "orientation, size and margins persist across explicit and automatic breaks" do
    page = PDF.new(size: :letter, orientation: :landscape)
    assert PDF.page_size(page) == {792, 612}
    page = PDF.add_page(page, orientation: :portrait, margin: {5, 10})
    assert PDF.page_size(page) == {612, 792}
    assert PDF.content_width(page) == 602

    page =
      page |> PDF.add_page(size: {100, 60}) |> PDF.paragraph("a\nb\nc", size: 10, leading: 20)

    assert page.page_index == 4
    assert PDF.remaining_height(page) == 20
    assert PDF.page_size(PDF.add_page(page)) == {100, 60}
    assert PDF.content_width(page) == 90
    assert PDF.page_size(PDF.add_page(page, size: :a4_landscape)) == {841.89, 595.28}
  end

  test "a short first body can move a group, table, space or paragraph to a larger body" do
    doc =
      PDF.new(
        size: {120, 100},
        margin: 10,
        header: region(10, "Normal"),
        first_page: [header: region(65, "Cover")]
      )

    assert PDF.remaining_height(doc) == 15

    for result <- [
          PDF.space(doc, 20),
          PDF.paragraph(doc, "title", size: 10, leading: 20, keep_with_next: 5),
          PDF.keep_together(doc, &PDF.space(&1, 20)),
          PDF.flow_block(doc, 20, fn page, x, y ->
            assert y == 20
            PDF.rect(page, x, y, 10, 10)
          end)
        ] do
      assert result.page_index == 2
      assert PDF.remaining_height(result) == 50
    end

    result = PDF.table(doc, [{"Label", 80}], [["row"]], size: 10, leading: 10, padding: 3)
    assert result.page_index == 2
    assert PDF.remaining_height(result) == 38
  end

  test "a larger first body cannot overflow onto a shorter continuation" do
    doc =
      PDF.new(
        size: {120, 100},
        margin: 10,
        footer: region(55, "Normal"),
        first_page: [footer: nil]
      )

    assert PDF.remaining_height(doc) == 80
    assert PDF.remaining_height(PDF.add_page(doc)) == 25
    assert_raise ArgumentError, fn -> doc |> PDF.space(60) |> PDF.space(30) end

    assert_raise ArgumentError, fn ->
      PDF.paragraph(doc, "a\nb\nc", leading: 30, widows: 2)
    end

    assert_raise ArgumentError, fn ->
      PDF.table(doc, [{"ID", 80}], Enum.map(1..10, &[&1]), size: 10, leading: 10, padding: 2)
    end
  end

  test "independent columns each begin on the first body with the same reserved regions" do
    doc =
      PDF.new(
        size: {220, 100},
        margin: 10,
        header: region(20, "Regular"),
        first_page: [header: nil]
      )

    build = fn col ->
      assert PDF.remaining_height(col) == 80
      col = col |> PDF.space(80) |> PDF.paragraph("line", size: 10, leading: 10)
      assert PDF.remaining_height(col) == 50
      col
    end

    result = PDF.columns(doc, [1, 1], [build, build])
    assert result.page_index == 2
    assert PDF.remaining_height(result) == 50
    assert PDF.render(result) =~ "/PageHeader"
    assert_received {"Regular", {220, 100}, 200, 10, 10}
  end

  test "registered fonts in page numbers are subset after formatting, including the last page" do
    font = File.read!(Path.join(__DIR__, "fixtures/tiny-unicode.ttf"))

    formatter = fn
      1, 3 -> nil
      2, 3 -> "Α"
      3, 3 -> "🚀"
    end

    doc =
      PDF.new(
        compress: false,
        size: {200, 130},
        margin: 20,
        page_numbers: [font: :tiny, size: 9, align: :left, format: formatter]
      )
      |> PDF.register_font(:tiny, font)
      |> PDF.add_page()
      |> PDF.add_page()

    pdf = PDF.render(doc)
    assert pdf =~ "<0001> <0391>"
    assert pdf =~ "<0002> <D83DDE80>"
    assert length(:binary.matches(pdf, "/FontFile2 ")) == 1
    assert length(:binary.matches(pdf, "20 7.0 Td")) == 2
  end

  test "invalid page and numbering settings fail explicitly" do
    for opts <- [
          [first_page: false],
          [first_page: [size: :a4]],
          [first_page: [header: :bad]],
          [orientation: :wide],
          [page_numbers: :yes],
          [page_numbers: [size: 0]],
          [page_numbers: [align: :justify]],
          [page_numbers: [position: :side]],
          [page_numbers: [format: &to_string/1]],
          [page_numbers: true, margin: 19]
        ] do
      assert_raise ArgumentError, fn -> PDF.new(opts) end
    end

    doc = PDF.new(header: region(20, "Report"), page_numbers: true)

    for opts <- [
          [size: :bad],
          [size: {110, 115}],
          [orientation: :wide],
          [margin: 10],
          [margin: -1]
        ] do
      assert_raise ArgumentError, fn -> PDF.add_page(doc, opts) end
    end

    assert_raise ArgumentError, fn ->
      PDF.columns(doc, 2, &PDF.add_page(&1, orientation: :landscape))
    end
  end

  @tag :tmp_dir
  test "late formatter errors leave an existing streaming file untouched", %{tmp_dir: dir} do
    file = Path.join(dir, "existing.txt")
    File.write!(file, "original")
    opts = [page_numbers: [format: fn _, _ -> :invalid end]]

    assert_raise ArgumentError, ~r/formatter/, fn ->
      PDF.write_stream!(file, opts, &PDF.add_page/1)
    end

    assert File.read!(file) == "original"
    assert File.ls!(dir) == ["existing.txt"]
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers retain per-page geometry and links after prepending contents", %{
    tmp_dir: dir
  } do
    opts = [
      size: {240, 300},
      margin: 24,
      header: region(16, "Report"),
      footer: region(14, "Private"),
      first_page: [header: region(38, "Cover"), footer: nil],
      table_of_contents: true,
      page_numbers: [
        format: "Page {page} of {total}",
        position: :top,
        align: :center,
        font: :courier,
        size: 10,
        color: "#FF0000"
      ]
    ]

    build = fn page ->
      page
      |> PDF.paragraph("Start", bookmark: true)
      |> PDF.paragraph([{"Go wide", link: {:page, 3}}])
      |> PDF.add_page(orientation: :landscape, margin: {30, 20})
      |> PDF.paragraph("Wide", bookmark: true, id: "wide")
      |> PDF.add_page()
      |> PDF.paragraph("Wide again")
      |> PDF.add_page(size: {240, 300}, margin: 24)
      |> PDF.paragraph([{"Back", link: "#wide"}])
    end

    paths =
      for mode <- [:buffered, :stream] do
        path = Path.join(dir, "#{mode}.pdf")

        case mode do
          :buffered -> PDF.write!(path, build.(PDF.new(opts)))
          :stream -> PDF.write_stream!(path, opts, build)
        end

        assert_received {"Cover", {240, 300}, 192, 24, 24}
        assert_received {"Report", {240, 300}, 192, 24, 24}
        assert_received {"Private", {240, 300}, 192, 24, 262}
        assert_received {"Report", {300, 240}, 240, 30, 20}
        assert_received {"Private", {300, 240}, 240, 30, 206}
        refute_received {_, _, _, _, _}
        path
      end

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_pages.py") | paths], stderr_to_stdout: true)

    assert status == 0, String.slice(output, -1500, 1500)
  end
end
