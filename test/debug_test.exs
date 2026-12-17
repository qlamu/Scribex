defmodule Scribex.DebugTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @opts [size: {200, 100}, margin: 10, compress: false]
  @style [font: :courier, size: 10, leading: 12]

  defp page, do: PDF.new([debug: true] ++ @opts)

  @tag :tmp_dir
  test "debug is opt-in in both writers and rejects invalid flags", %{tmp_dir: dir} do
    build = &PDF.paragraph(&1, "Draft")
    file = Path.join(dir, "draft.pdf")

    off = @opts ++ [debug: false]
    original = PDF.render(build.(PDF.new(@opts)))
    refute original =~ " re S Q"
    assert PDF.render(build.(PDF.new(off))) == original
    :ok = PDF.write_stream!(file, @opts, build)
    streamed = File.read!(file)
    :ok = PDF.write_stream!(file, off, build)
    assert File.read!(file) == streamed

    assert_raise ArgumentError, "debug must be boolean", fn -> PDF.new(debug: "true") end

    assert_raise ArgumentError, "debug must be boolean", fn ->
      PDF.write_stream!(file, [debug: 1], build)
    end

    assert File.read!(file) == streamed
  end

  test "aligned text, spacing and overflow use final coordinates and preserve the cursor" do
    doc =
      page()
      |> PDF.paragraph("abc", @style ++ [align: :right])
      |> PDF.space(4)
      |> PDF.text(196, 50, "ABC", font: :courier, size: 10)
      |> PDF.text(270, 70, "def", font: :courier, size: 10)

    assert PDF.remaining_height(doc) == 64
    pdf = PDF.render(doc)
    assert pdf =~ "0.55 w 172.0 78 18.0 12 re S Q"
    assert pdf =~ "[1 2] 0 d 10 74 180 4 re S Q"
    assert pdf =~ "1.5 w 196 46.0 3 14.0 re S Q"
    assert pdf =~ "1.5 w 199 26.0 0 14.0 re S Q"
  end

  test "margins and repeating regions follow each page and gaps move with breaks" do
    region = {10, fn page, _, _ -> page end}

    pdf =
      PDF.new(@opts ++ [debug: true, header: region, footer: region, first_page: [header: nil]])
      |> PDF.space(66)
      |> PDF.space(8)
      |> PDF.add_page(size: {240, 150}, margin: {15, 20})
      |> PDF.render()

    assert pdf =~ "[5 3] 0 d 10 10 180 80 re S Q"
    assert pdf =~ "[1 2] 0 d 10 72 180 8 re S Q"
    assert pdf =~ "[5 3] 0 d 15 20 210 110 re S Q"
    assert pdf =~ "[3 2] 0 d 15 120 210 10 re S Q"
    assert pdf =~ "[3 2] 0 d 15 20 210 10 re S Q"
    assert length(:binary.matches(pdf, "[3 2] 0 d")) == 5
  end

  test "columns close at page boundaries and frames follow placed content" do
    pdf =
      page()
      |> PDF.columns(2, [gap: 20], fn column ->
        column |> PDF.space(80) |> PDF.next_column() |> PDF.space(70) |> PDF.space(12)
      end)
      |> PDF.container([padding: 5], &PDF.space(&1, 10))
      |> PDF.flow_block(8, fn page, _, _ -> page end)
      |> PDF.render()

    assert pdf =~ "10 10 80.0 80 re S Q"
    assert pdf =~ "110.0 20 80.0 70 re S Q"
    assert pdf =~ "10 78 80.0 12 re S Q"
    assert pdf =~ "[3 2] 0 d 10 58 180 20 re S Q"
    assert pdf =~ "[3 2] 0 d 10 50 180 8 re S Q"
  end

  test "impossible layouts retain the error and add dimensions only when debugging" do
    assert_raise ArgumentError, "paragraph does not fit the page", fn ->
      PDF.paragraph(PDF.new(@opts), "x", width: 181)
    end

    assert_raise ArgumentError, ~r/width needs 181 pt, 180 pt available/, fn ->
      PDF.paragraph(page(), "x", width: 181)
    end

    assert_raise ArgumentError, ~r/height needs 81 pt, 80 pt available/, fn ->
      PDF.space(page(), 81)
    end

    for {doc, message} <- [
          {PDF.new(@opts), "table header is taller than the page"},
          {page(), ~r/height needs 92 pt, 80 pt available/}
        ] do
      assert_raise ArgumentError, message, fn ->
        PDF.table(doc, [{"A", 100}], [["a"]], size: 10, leading: 12, padding: 40)
      end
    end

    assert_raise ArgumentError, ~r/width needs 200 pt, 180 pt available/, fn ->
      PDF.table(page(), [{"A", 100}, {"B", 100}], [["a", "b"]])
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers preserve tagged text, table fragments and page breaks", %{tmp_dir: dir} do
    build = fn doc ->
      rows = Stream.map(1..9, fn n -> ["Item #{n}", n] end)

      doc
      |> PDF.text(5, 9, "Draft", size: 8, opacity: 0.8)
      |> PDF.table([{"Item", 100}, {"Count", 80}], rows,
        borders: :none,
        size: 10,
        leading: 12,
        padding: 3
      )
    end

    opts = @opts ++ [tagged: true]
    debug = opts ++ [debug: true]
    plain = Path.join(dir, "plain.pdf")
    guided = Path.join(dir, "guided.pdf")
    streamed = Path.join(dir, "stream.pdf")
    PDF.write!(plain, build.(PDF.new(opts)))
    PDF.write!(guided, build.(PDF.new(debug)))
    PDF.write_stream!(streamed, debug, build)

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_debug.py"), plain, guided, streamed],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end
end
