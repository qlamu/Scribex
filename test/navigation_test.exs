defmodule Scribex.NavigationTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  test "an empty outline adds no contents pages or navigation objects" do
    assert PDF.render(PDF.new(table_of_contents: true)) == PDF.render(PDF.new())
    pdf = PDF.new() |> PDF.destination("only") |> PDF.render()
    assert pdf =~ "/Dests"
    refute pdf =~ "/Outlines"
  end

  test "Unicode titles are independent of page fonts and output is deterministic" do
    doc =
      PDF.new()
      |> PDF.bookmark("Section (🚀)", id: "目次")
      |> PDF.paragraph([{"jump", link: {:dest, "目次"}}])

    pdf = PDF.render(doc)
    assert pdf == PDF.render(doc)
    assert pdf =~ "/Title <FEFF00530065006300740069006F006E00200028D83DDE800029>"
    assert pdf =~ "/Dest <FEFF76EE6B21>"
  end

  test "destinations follow a group to its final page, including nested groups" do
    doc =
      PDF.new(size: {100, 100}, margin: 10, compress: false)
      |> PDF.space(70)
      |> PDF.keep_together(fn outer ->
        outer
        |> PDF.space(5)
        |> PDF.keep_together(fn inner ->
          inner |> PDF.destination("label") |> PDF.paragraph("label", size: 10, leading: 12)
        end)
      end)

    assert [%{page: 2, top: 85}] = doc.marks
    assert PDF.render(doc) =~ "/XYZ 10 85 null"
  end

  test "bad targets, duplicate IDs and invalid hierarchy are rejected" do
    doc = PDF.new()

    for id <- ["", " ", <<255>>, "a\0b", nil, "scribex:page:2"] do
      assert_raise ArgumentError, fn -> PDF.destination(doc, id) end
    end

    for target <- ["#", {:dest, ""}, {:page, 0}, {:page, 1.5}] do
      assert_raise ArgumentError, fn -> PDF.paragraph(doc, [{"go", link: target}]) end
    end

    assert_raise ArgumentError, ~r/unknown page/, fn ->
      doc |> PDF.paragraph([{"go", link: {:page, 2}}]) |> PDF.render()
    end

    assert_raise ArgumentError, ~r/duplicate destination/, fn ->
      doc |> PDF.destination("id") |> PDF.paragraph("more", id: "id") |> PDF.render()
    end

    assert_raise ArgumentError, ~r/skip a parent/, fn ->
      doc |> PDF.bookmark("Missing parent", level: 2) |> PDF.render()
    end

    assert_raise ArgumentError, fn -> PDF.bookmark(doc, "title", level: 0) end
    assert_raise ArgumentError, fn -> PDF.paragraph(doc, "title", level: 1) end

    assert_raise ArgumentError, fn ->
      PDF.transform(doc, [], &PDF.destination(&1, "bad"))
    end
  end

  @tag :tmp_dir
  test "unresolved links on flushed pages fail atomically", %{tmp_dir: dir} do
    path = Path.join(dir, "report.pdf")
    File.write!(path, "original")

    assert_raise ArgumentError, ~r/unknown destination.*missing/, fn ->
      PDF.write_stream!(path, fn doc ->
        doc |> PDF.paragraph([{"go", link: "#missing"}]) |> PDF.add_page()
      end)
    end

    assert File.read!(path) == "original"
    assert File.ls!(dir) == ["report.pdf"]
  end

  @tag :reader
  @tag :tmp_dir
  test "the summary, outline and contents jump to a paginated table in both writers", %{
    tmp_dir: dir
  } do
    for contents <- [false, [title: "Index", size: 10, leading: 10]] do
      opts = [
        size: {200, 140},
        margin: 20,
        page_numbers: true,
        table_of_contents: contents,
        header: {10, fn page, x, y -> PDF.text(page, x, y + 8, "Report", size: 8) end}
      ]

      build = fn doc ->
        rows =
          Stream.map(
            [[[{"Back", link: {:dest, "summary"}}], [{"Web", link: "https://example.org"}]]],
            fn row ->
              send(self(), :row)
              row
            end
          )

        doc
        |> PDF.paragraph(["See ", {"dispatch", link: "#détails"}],
          id: "summary",
          bookmark: "Summary",
          size: 10,
          leading: 14
        )
        |> PDF.space(40)
        |> PDF.table([{"Item", 80}, {"Source", 80}], rows,
          size: 10,
          leading: 10,
          padding: 2,
          heading:
            {["Dé", {"tails", color: "#228833"}],
             size: 10, leading: 14, id: "détails", bookmark: true, level: 2}
        )
        |> PDF.keep_together(fn group ->
          group
          |> PDF.space(6)
          |> PDF.bookmark("Item", level: 3)
          |> PDF.paragraph([{"First", link: {:page, 1}}], size: 10, leading: 10)
        end)
        |> PDF.bookmark("Notes", level: 2)
        |> PDF.paragraph("End",
          id: "end",
          bookmark: true,
          keep_with_next: 30,
          size: 10,
          leading: 12
        )
      end

      check(dir, if(contents, do: "contents", else: "body"), opts, build)
      assert_received :row
      assert_received :row
      refute_received :row
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "contents overflow and wrapped internal links honor final page numbers", %{tmp_dir: dir} do
    opts = [
      size: {170, 100},
      margin: 20,
      page_numbers: true,
      compress: false,
      table_of_contents: [size: 10, leading: 10, font: :courier]
    ]

    build = fn doc ->
      Enum.reduce(1..10, doc, fn i, page ->
        page = if i == 1, do: page, else: PDF.add_page(page)
        page = PDF.bookmark(page, "Title #{i}", id: "s#{i}")

        if i == 1 do
          PDF.paragraph(page, [{"ABCDEF", link: "#s10"}],
            font: :courier,
            size: 10,
            leading: 10,
            width: 18
          )
        else
          PDF.paragraph(page, "body #{i}")
        end
      end)
    end

    check(dir, "overflow", opts, build)
  end

  defp check(dir, mode, opts, build) do
    buffered = Path.join(dir, "#{mode}-buffered.pdf")
    streamed = Path.join(dir, "#{mode}-streamed.pdf")
    File.write!(buffered, PDF.render(build.(PDF.new(opts))))
    PDF.write_stream!(streamed, opts, build)

    {output, status} =
      System.cmd(
        "python3",
        [Path.join(__DIR__, "read_navigation.py"), mode, buffered, streamed],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end
end
