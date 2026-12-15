defmodule Scribex.AdvancedTableTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @opts [font: :courier, header_font: :courier_bold, size: 10, leading: 10, padding: 2]
  defp count(pdf, bytes), do: length(:binary.matches(pdf, bytes))
  defp shown(text), do: "<" <> Base.encode16(text) <> "> Tj"

  test "rows beyond the automatic width sample wrap to the established grid" do
    doc = PDF.new(size: {100, 160}, margin: 10, compress: false)

    rows =
      Stream.map(1..51, fn
        51 -> ["ABCDEF", 51]
        i -> ["tag", i]
      end)

    pdf = PDF.table(doc, [{"ID", :auto}, {"Row", {:flex, 1}}], rows, @opts) |> PDF.render()
    assert count(pdf, shown("tag")) == 50
    assert count(pdf, shown("ABC")) == 1
    assert count(pdf, shown("DEF")) == 1
  end

  test "automatic columns shrink within the body and proportional columns respect glyph widths" do
    doc = PDF.new(size: {100, 160}, margin: 10, compress: false)
    columns = [{"A", :auto}, {"B", {:flex, 1}}, {"C", {:flex, 2}}]
    rows = [["123456789012345", "b", "c"]]
    pdf = PDF.table(doc, columns, rows, @opts) |> PDF.render()
    assert pdf =~ shown("123456789")
    assert pdf =~ shown("012345")
    assert pdf =~ "72.0 124 Td <62>"
    assert pdf =~ "82.0 124 Td <63>"

    assert_raise ArgumentError, ~r/column widths/, fn ->
      PDF.table(doc, [{"A", 71}, {"B", :auto}], [], @opts)
    end
  end

  test "empty tables can carry totals and omit borders" do
    pdf =
      PDF.new(compress: false)
      |> PDF.table(
        [{"Key", :auto}, {"Amount", {:flex, 1}}],
        [],
        [footer: [{"Empty", colspan: 2}], borders: :none] ++ @opts
      )
      |> PDF.render()

    assert count(pdf, shown("Empty")) == 1
    refute pdf =~ " RG "
  end

  test "subtotal and total use the same widths as the body and appear once" do
    columns = [{"ID", :auto}, {"Amount", {:flex, 1}}]

    opts =
      [footer_font: :courier_bold, footer_rows: [["Subtotal", "10"], ["Total", "12"]]] ++ @opts

    doc = PDF.new(size: {160, 76}, margin: 10, compress: false)
    pdf = doc |> PDF.table(columns, [["A", "10"]], opts) |> PDF.render()
    assert count(pdf, "/Type /Page ") == 1
    assert pdf =~ "64.0 40 Td <3130>"
    assert pdf =~ "64.0 26 Td <3130>"
    assert count(pdf, shown("Subtotal")) == 1
    assert count(pdf, shown("Total")) == 1

    assert_raise ArgumentError, fn ->
      PDF.table(doc, columns, [], [footer: ["X", "Y"]] ++ opts)
    end
  end

  test "a rowspan with extra padding can break after its first line" do
    doc = PDF.new(size: {160, 52}, margin: 10, compress: false)
    rows = [[{"A\nB", rowspan: 2, padding: 4}, "one"], ["two"]]
    pdf = doc |> PDF.table([{"Key", 60}, {"Value", 60}], rows, @opts) |> PDF.render()
    assert count(pdf, "/Type /Page ") == 2
    for text <- ~w(A B one two), do: assert(count(pdf, shown(text)) == 1)
  end

  test "tall rowspans retain each line and repeat only the header across pages" do
    items = Enum.map(1..10, &"item-#{&1}")

    rows = [
      [{Enum.join(items, "\n"), rowspan: 3}, "one"],
      ["two"],
      ["three"]
    ]

    doc = PDF.new(size: {160, 76}, margin: 10, compress: false)
    pdf = doc |> PDF.table([{"Key", 65}, {"Value", 65}], rows, @opts) |> PDF.render()
    assert count(pdf, "/Type /Page ") >= 3
    assert count(pdf, shown("Key")) == count(pdf, "/Type /Page ")
    for text <- items ++ ~w(one two three), do: assert(count(pdf, shown(text)) == 1)
  end

  test "a group of merged cells moves together and supports simultaneous row and column spans" do
    doc = PDF.new(size: {160, 100}, margin: 10, compress: false)
    columns = [{"A", 40}, {"B", 40}, {"C", 40}]
    rows = [["1", "2", "3"], [{"merged", rowspan: 2, colspan: 2}, "4"], ["5"]]
    result = doc |> PDF.space(25) |> PDF.table(columns, rows, @opts)
    assert length(result.finished) == 1
    assert PDF.remaining_height(result) == 38
    assert count(PDF.render(result), shown("merged")) == 1
  end

  test "invalid cell spans, styles and column weights fail explicitly" do
    doc = PDF.new()
    columns = [{"A", 60}, {"B", 60}, {"C", 60}]

    for rows <- [
          [[{"x", colspan: 4}]],
          [["1", {"x", rowspan: 2}, "3"], [{"overlap", colspan: 2}]],
          [[{"x", rowspan: 2}, "2", "3"]],
          [[{"x", rowspan: 0}, "2", "3"]],
          [[{"x", padding: -1}, "2", "3"]],
          [[{"x", valign: :wrong}, "2", "3"]]
        ] do
      assert_raise ArgumentError, fn -> PDF.table(doc, columns, rows) end
    end

    assert_raise ArgumentError, fn -> PDF.table(doc, [{"X", {:flex, 0}}], []) end
    assert_raise ArgumentError, fn -> PDF.table(doc, columns, [], borders: :invalid) end
    assert_raise ArgumentError, fn -> PDF.table(doc, columns, [], footer: ["only one cell"]) end
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers respect table geometry, link translation and final totals", %{tmp_dir: dir} do
    opts = [size: {240, 144}, margin: 20, page_numbers: true]
    columns = [{"ID", 40}, {"Item", :auto}, {"Qty", {:flex, 1}}, {"Cost", {:flex, 2}, :right}]

    rows = [
      [{"A", rowspan: 2, valign: :middle}, "Book", "1", "10"],
      [{"Mail", colspan: 2, padding: 3, background: "#FFDD88", valign: :bottom}, "2\nfee"],
      ["B", "Pen", "1", "4"]
    ]

    build = fn doc ->
      source =
        Stream.map(rows, fn row ->
          send(self(), :row)
          row
        end)

      doc
      |> PDF.space(8)
      |> PDF.keep_together(fn group ->
        group
        |> PDF.paragraph([{"List", link: "https://example.org"}],
          font: :courier,
          size: 10,
          leading: 10
        )
        |> PDF.flow_block(10, fn page, x, y -> PDF.rect(page, x, y, 35, 6, fill: "#336633") end)
      end)
      |> PDF.table(
        columns,
        source,
        [
          striped: {"#DDEEFF", "#BBCCDD"},
          borders: :all,
          border_width: 2,
          border_color: "#000000",
          footer: [{"Total", colspan: 3}, "16"],
          footer_fill: "#33DD99"
        ] ++ @opts
      )
    end

    paths = [Path.join(dir, "buffered.pdf"), Path.join(dir, "stream.pdf")]
    PDF.write!(hd(paths), build.(PDF.new(opts)))
    PDF.write_stream!(List.last(paths), opts, build)
    for _ <- 1..6, do: assert_received(:row)
    refute_received :row

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_advanced_table.py") | paths],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end
end
