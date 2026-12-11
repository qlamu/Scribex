defmodule Scribex.TableSectionsTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  defp count(pdf, bytes), do: length(:binary.matches(pdf, bytes))

  test "ordinary cells, charlists and nested chardata retain their original rendering" do
    render = fn cells ->
      PDF.new() |> PDF.table([{"Value", 100}], Enum.map(cells, &[&1])) |> PDF.render()
    end

    assert render.([123, ~c"café", [~c"caf", "é"], [], :atom]) ==
             render.(["123", "café", "café", "", "atom"])
  end

  test "exactly enough space keeps a multiline heading, header and first row on the current page" do
    table = fn doc, rows ->
      PDF.table(doc, [{"ID", 80}], rows,
        size: 10,
        leading: 10,
        padding: 2,
        heading: {"Section\none", font: :courier, size: 10, leading: 10}
      )
    end

    doc = PDF.new(size: {120, 100}, margin: 10, compress: false)
    # The group occupies 48 points: two heading lines and two 14-point table rows.
    for {used, pages} <- [{32, 1}, {33, 2}] do
      pdf =
        doc
        |> PDF.paragraph("Intro", size: 10, leading: used)
        |> table.([["one"]])
        |> PDF.render()

      assert count(pdf, "/Type /Page ") == pages

      if pages == 2 do
        [_, first, second] = :binary.split(pdf, ">>\nstream\n", [:global])
        refute first =~ Base.encode16("Section")
        for text <- ["Section", "one", "ID"], do: assert(second =~ Base.encode16(text))
      end
    end

    empty = doc |> PDF.paragraph("Intro", size: 10, leading: 47) |> table.([]) |> PDF.render()
    assert count(empty, "/Type /Page ") == 2
    assert count(empty, Base.encode16("Section")) == 1
  end

  test "impossible headings and explicit page breaks inside table text raise before writing" do
    doc = PDF.new(size: {120, 80}, margin: 10)

    assert_raise ArgumentError, ~r/header and a row/, fn ->
      PDF.table(doc, [{"ID", 80}], [["first"]], heading: {"Title", leading: 30})
    end

    assert_raise ArgumentError, ~r/heading and header/, fn ->
      PDF.table(doc, [{"ID", 80}], [], heading: {"Title", leading: 50})
    end

    assert_raise ArgumentError, ~r/form feeds/, fn ->
      PDF.table(doc, [{"ID", 80}], [[[{"a\fb", color: "#123456"}]]])
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "linked and styled cells wrap, align and continue under the repeated column labels", %{
    tmp_dir: dir
  } do
    opts = [size: {144, 132}, margin: 20, page_numbers: true]
    url = "https://example.org/track/A(1)?a=1&b=2"

    build = fn doc ->
      cell = [
        "X",
        {"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef", font: :courier_bold, color: "#FF0000", link: url},
        "!"
      ]

      rows =
        Stream.map([[cell]], fn row ->
          send(self(), :row)
          row
        end)

      doc
      |> PDF.paragraph("intro\none\ntwo", size: 10, leading: 20)
      |> PDF.table([{[{"ID", color: "#000000"}], 54, :right}], rows,
        font: :courier,
        size: 10,
        leading: 12,
        padding: 3,
        heading: {"Shipments", font: :courier, size: 10, leading: 14}
      )
    end

    buffered = Path.join(dir, "buffered.pdf")
    streamed = Path.join(dir, "streamed.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(streamed, opts, build)
    assert_received :row
    assert_received :row
    refute_received :row

    {output, status} =
      System.cmd(
        "python3",
        [Path.join(__DIR__, "read_linked_table.py"), buffered, streamed, url],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end
end
