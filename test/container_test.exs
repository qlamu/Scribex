defmodule Scribex.ContainerTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @style [font: :courier, size: 10, leading: 10]
  @theme [spacing: [small: 4, gap: 10], colors: [paper: "#FFFFFF", rule: "#FF0000"]]
  defp page, do: PDF.new(size: {200, 100}, margin: 10, theme: @theme, compress: false)
  defp text(doc, value), do: PDF.paragraph(doc, value, @style)

  test "a nested frame measures wrapped text, component blocks and borders once" do
    opts = [
      width: 100,
      align: :right,
      padding: {:small, 2},
      border: :rule,
      border_width: 2,
      background: :paper,
      radius: :small
    ]

    for {used, index, left} <- [{38, 1, 0}, {39, 2, 38}] do
      doc =
        page()
        |> PDF.register_component(:dot, {10, 10}, &PDF.circle(&1, 5, 5, 5, fill: :rule))
        |> PDF.space(used)
        |> PDF.container(opts, fn box ->
          assert PDF.content_width(box) == 88

          PDF.container(box, [padding: 2], fn inner ->
            send(self(), :built)
            assert PDF.content_width(inner) == 84
            assert PDF.measure_paragraph(inner, "123456789012345", @style).height == 20

            inner
            |> text("123456789012345")
            |> PDF.flow_block(10, &PDF.component(&1, &2, &3, :dot))
          end)
        end)

      assert_received :built
      refute_received :built
      assert doc.page_index == index
      assert PDF.remaining_height(doc) == left
      assert PDF.content_width(doc) == 180
      pdf = PDF.render(doc)
      assert pdf =~ "1.0 1.0 1.0 rg 1.0 0.0 0.0 RG 2 w"
      assert pdf =~ "c h B Q"
      assert pdf =~ "/Component1 Do"
    end
  end

  test "aligned cells move their annotations and destinations together" do
    cells = [
      fn cell ->
        assert PDF.content_width(cell) == 100
        PDF.space(cell, 30)
      end,
      fn cell ->
        assert PDF.content_width(cell) == 50
        PDF.paragraph(cell, [{"Go", link: "#go"}], [id: "go"] ++ @style)
      end
    ]

    for {align, top} <- [top: 85, middle: 75, bottom: 65] do
      doc = PDF.row(page(), cells, widths: [2, 1], gap: :gap, padding: {10, 5}, valign: align)
      assert PDF.remaining_height(doc) == 40
      assert doc.links == [{{:dest, "go"}, [130, top - 10, 142, top]}]
      assert [%{top: y, left: x}] = doc.marks
      assert {x, y} == {130, top}
    end
  end

  test "grid keeps incomplete rows at track width and drops the gap on a break" do
    cell = fn cell ->
      assert PDF.content_width(cell) == 85
      PDF.space(cell, 24)
    end

    doc = PDF.grid(page(), 2, List.duplicate(cell, 5), gap: :gap, row_gap: 5)
    assert doc.page_index == 2
    assert PDF.remaining_height(doc) == 56
  end

  test "a split nested row repeats its frame and maps late destinations to the right page" do
    cells = [
      fn cell ->
        cell |> text(Enum.join(1..7, "\n")) |> PDF.paragraph("end", [id: "late"] ++ @style)
      end,
      &text(&1, "b")
    ]

    doc =
      page()
      |> PDF.space(5)
      |> PDF.container([padding: 2], fn box ->
        PDF.row(box, cells, padding: 3, background: :paper)
      end)

    assert doc.page_index == 3
    assert PDF.remaining_height(doc) == 60
    assert [%{page: 3, top: top}] = doc.marks
    assert top == 85
    assert length(:binary.matches(PDF.render(doc), "re f Q")) == 2
  end

  test "continuous columns move the whole frame and restore the outer cursor" do
    doc =
      PDF.columns(page(), 2, [gap: 20], fn column ->
        column
        |> PDF.space(65)
        |> PDF.container([width: 60, align: :center], fn box ->
          box |> PDF.destination("a") |> text("a\nb")
        end)
      end)

    assert [%{page: 1, left: x}] = doc.marks
    assert x == 120
    assert PDF.remaining_height(doc) == 15
  end

  test "first-page overrides and changed margins affect the available body" do
    header = {30, fn page, _, _ -> page end}

    for {normal, first, index, remaining} <- [{header, nil, 1, 0}, {nil, header, 2, 10}] do
      doc =
        PDF.new(size: {200, 100}, margin: 10, header: normal, first_page: [header: first])
        |> PDF.space(10)
        |> PDF.container([padding: 5], &PDF.space(&1, 60))

      assert doc.page_index == index
      assert PDF.remaining_height(doc) == remaining

      doc =
        doc
        |> PDF.add_page(size: {120, 150}, margin: 15)
        |> PDF.container([padding: 5], fn box ->
          assert PDF.content_width(box) == 80
          PDF.space(box, 70)
        end)

      assert PDF.remaining_height(doc) == if(normal, do: 10, else: 40)
    end
  end

  test "rejects invalid dimensions, options, callbacks and unsupported contexts" do
    doc = page()

    for opts <- [
          nil,
          [padding: 1, padding: 2],
          [padding: -1],
          [padding: {0, 40}],
          [padding: 90],
          [width: 181],
          [width: 0],
          [align: :top],
          [background: :missing],
          [border: "red"],
          [border_width: 2],
          [border: :rule, border_width: 0],
          [radius: -1],
          [bad: 1]
        ] do
      assert_raise ArgumentError, fn -> PDF.container(doc, opts, & &1) end
    end

    for opts <- [[gap: -1], [gap: 180], [valign: :right], [widths: [1]], [widths: [0, 1]]] do
      assert_raise ArgumentError, fn -> PDF.row(doc, [& &1, & &1], opts) end
    end

    assert_raise ArgumentError, fn -> PDF.grid(doc, 0, [& &1]) end
    assert_raise ArgumentError, fn -> PDF.grid(doc, 2, [& &1], row_gap: -1) end
    assert_raise ArgumentError, fn -> PDF.grid(doc, 10_000_000, [& &1]) end
    assert_raise ArgumentError, fn -> PDF.row(doc, []) end
    assert_raise ArgumentError, fn -> PDF.container(doc, fn _ -> doc end) end
    assert_raise ArgumentError, fn -> PDF.container(doc, &PDF.add_page(&1, margin: 1)) end

    assert_raise ArgumentError, fn ->
      PDF.flow_block(doc, 10, fn p, _, _ -> PDF.row(p, [& &1]) end)
    end

    assert_raise ArgumentError, fn ->
      PDF.keep_together(doc, &PDF.container(&1, fn box -> text(box, "a\fb") end))
    end
  end

  @tag :tmp_dir
  test "a split container streams before returning and a late failure preserves the destination",
       %{tmp_dir: dir} do
    path = Path.join(dir, "existing.pdf")
    File.write!(path, "original")

    assert_raise RuntimeError, "late failure", fn ->
      PDF.write_stream!(path, [size: {200, 100}, margin: 10], fn doc ->
        PDF.container(doc, [padding: 5], fn box ->
          rows =
            Stream.map(1..20, fn n ->
              send(self(), :row)
              [n]
            end)

          drawn = PDF.table(box, [{"N", 80}], rows, [padding: 2] ++ @style)
          assert drawn.columns.parent.output.offset > doc.output.offset
          assert drawn.finished == []
          raise "late failure"
        end)
      end)
    end

    for _ <- 1..20, do: assert_received(:row)
    refute_received :row
    assert File.read!(path) == "original"
  end

  @tag :reader
  @tag :tmp_dir
  test "a framed table repeats labels and keeps links across streamed fragments", %{tmp_dir: dir} do
    opts = [
      size: {220, 140},
      margin: 20,
      theme: @theme,
      header: {10, fn page, x, y -> PDF.text(page, x, y + 8, "Report", size: 8) end},
      footer: {10, fn page, x, y -> PDF.text(page, x, y + 8, "Private", size: 8) end}
    ]

    frame = [padding: :small, border: :rule, width: 120, align: :right]

    build = fn doc ->
      rows = Stream.map(1..6, fn n -> [[{"ID#{n}", link: "#start"}]] end)

      doc
      |> text("Intro")
      |> PDF.container(frame, fn box ->
        box
        |> PDF.bookmark("Table", id: "start")
        |> PDF.table([{"Key", {:flex, 1}}], rows, [padding: 2] ++ @style)
      end)
      |> text("After")
    end

    buffered = Path.join(dir, "buffered.pdf")
    streamed = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(streamed, opts, build)

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_container.py"), buffered, streamed],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end

  @tag :reader
  @tag :tmp_dir
  test "the bundled report renders identically with both writers", %{tmp_dir: dir} do
    script = Path.expand("../examples/report.exs", __DIR__)

    paths =
      for mode <- ["buffered", "stream"] do
        path = Path.join(dir, mode <> ".pdf")
        args = ["-pa", Application.app_dir(:scribex, "ebin"), script, path]
        args = if mode == "buffered", do: args ++ [mode], else: args
        {output, status} = System.cmd("elixir", args, stderr_to_stdout: true)
        assert status == 0, output
        path
      end

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_report.py") | paths],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end
end
