defmodule Scribex.ColumnsTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @style [font: :courier, size: 10, leading: 10]
  defp page, do: PDF.new(size: {200, 100}, margin: 10, compress: false)
  defp text(doc, value), do: PDF.paragraph(doc, value, @style)

  test "independent column weights divide remaining width and restore full-width flow" do
    doc =
      page()
      |> PDF.space(5)
      |> PDF.columns([0.6, 0.4],
        gap: 20,
        do: [
          fn left ->
            assert PDF.content_width(left) == 96
            assert PDF.measure_paragraph(left, "1234567890123456", @style).line_count == 1
            text(left, "left\ntwo")
          end,
          fn right ->
            assert PDF.content_width(right) == 64
            assert PDF.remaining_height(right) == 75
            assert PDF.measure_paragraph(right, "1234567890123456", @style).line_count == 2
            text(right, "right")
          end
        ]
      )

    assert PDF.content_width(doc) == 180
    assert PDF.remaining_height(doc) == 55
    pdf = doc |> text("after") |> PDF.render()
    assert pdf =~ "10 75 Td <6C656674>"
    assert pdf =~ "126.0 75 Td <7269676874>"
    assert pdf =~ "10 55 Td <6166746572>"
  end

  test "continuous flow fills columns from the starting cursor and honors explicit breaks" do
    doc =
      page()
      |> PDF.space(60)
      |> PDF.columns(2,
        gap: 20,
        do: fn col ->
          col
          |> text("A\nB\nC")
          |> PDF.next_column()
          |> text("D")
          |> PDF.next_column()
          |> text("E\fF")
        end
      )

    assert doc.page_index == 3
    assert PDF.remaining_height(doc) == 70
    pdf = PDF.render(doc)
    assert pdf =~ "10 20 Td <41>"
    assert pdf =~ "110.0 20 Td <43>"
    assert pdf =~ "10 80 Td <44>"
    assert pdf =~ "110.0 80 Td <45>"
    assert pdf =~ "10 80 Td <46>"
  end

  test "widow control and full-width flow use the deepest column" do
    doc =
      PDF.columns(page(), 2, [gap: 20], fn col ->
        PDF.paragraph(col, Enum.join(1..9, "\n"), [widows: 2] ++ @style)
      end)

    assert doc.page_index == 1
    assert PDF.remaining_height(doc) == 10
    assert PDF.render(doc) =~ "110.0 80 Td <38>"
  end

  test "oversized rows continue through partial columns under repeated labels" do
    doc =
      page()
      |> PDF.space(30)
      |> PDF.columns(2, fn col ->
        PDF.table(col, [{"ID", 60}], [[Enum.join(1..10, "\n")]], [padding: 2] ++ @style)
      end)

    # Each partial column holds three lines plus its label and padding.
    assert doc.page_index == 2
    assert PDF.remaining_height(doc) == 22
    assert length(:binary.matches(PDF.render(doc), "<4944> Tj")) == 3
  end

  test "a side-by-side group can move as a unit without re-running its callbacks" do
    build = fn col ->
      send(self(), :built)
      text(col, "a\nb")
    end

    doc =
      page()
      |> PDF.space(70)
      |> PDF.keep_together(fn group ->
        PDF.columns(group, [1, 1], do: [build, build])
      end)

    assert doc.page_index == 2
    assert PDF.remaining_height(doc) == 60
    assert_received :built
    assert_received :built
    refute_received :built
  end

  test "rejects impossible widths, malformed builders and breaks outside columns" do
    doc = page()
    assert_raise ArgumentError, fn -> PDF.columns(doc, 2, gap: 180, do: & &1) end
    assert_raise ArgumentError, fn -> PDF.columns(doc, 0, do: & &1) end
    assert_raise ArgumentError, fn -> PDF.columns(doc, [1, 0], do: [& &1, & &1]) end
    assert_raise ArgumentError, fn -> PDF.columns(doc, [1, 2], do: [& &1]) end
    assert_raise ArgumentError, fn -> PDF.columns(doc, [1], do: [fn _ -> doc end]) end
    assert_raise ArgumentError, fn -> PDF.columns(doc, 2, do: fn _ -> nil end) end
    assert_raise ArgumentError, fn -> PDF.next_column(doc) end

    assert_raise ArgumentError, fn ->
      PDF.columns(doc, 2, do: &PDF.columns(&1, 2, do: fn inner -> inner end))
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "columns paginate with repeated headers, links and navigation in both writers", %{
    tmp_dir: dir
  } do
    opts = [
      size: {220, 140},
      margin: 20,
      page_numbers: true,
      header: {10, fn page, x, y -> PDF.text(page, x, y + 8, "Report", size: 8) end},
      footer: {10, fn page, x, y -> PDF.text(page, x, y + 8, "Private", size: 8) end}
    ]

    build = fn doc ->
      doc
      |> PDF.space(10)
      |> PDF.columns(2, [gap: 20], &flow/1)
      |> text("full")
      |> PDF.add_page()
      |> PDF.columns([2, 1],
        gap: 30,
        do: [
          fn left -> text(left, Enum.map_join(1..10, "\n", &"Left#{&1}")) end,
          fn right ->
            PDF.paragraph(
              right,
              [{"Right", link: "#jump"}],
              [id: "right", bookmark: true] ++ @style
            )
          end
        ]
      )
      |> text("last")
    end

    buffered = Path.join(dir, "buffered.pdf")
    streamed = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(streamed, opts, build)
    for _ <- 1..16, do: assert_received(:row)
    refute_received :row

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_columns.py"), buffered, streamed],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end

  defp flow(col) do
    rows =
      Stream.map(1..8, fn i ->
        send(self(), :row)
        [[{"Row#{i}", link: "#right"}]]
      end)

    col
    |> text("a\nb\nc\nd\ne\nf")
    |> PDF.keep_together(fn group ->
      group
      |> PDF.paragraph([{"Jump", link: "#right"}], [id: "jump", bookmark: true] ++ @style)
      |> text("next")
    end)
    |> PDF.table([{"Key", {:flex, 1}}], rows, [padding: 2] ++ @style)
  end
end
