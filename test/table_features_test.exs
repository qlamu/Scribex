defmodule Scribex.TableFeaturesTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @opts [font: :courier, header_font: :courier_bold, size: 10, leading: 10, padding: 2]
  defp count(pdf, bytes), do: length(:binary.matches(pdf, bytes))
  defp shown(text), do: "<" <> Base.encode16(text) <> "> Tj"

  test "styles see typed body values once at their logical coordinates and precede explicit options" do
    rows = [[{"x", rowspan: 2}, {-42, color: "#0000FF"}], [12]]

    style = fn value, row, col ->
      send(self(), {value, row, col})

      if value == -42,
        do: [color: "#FF0000", background: :warn, padding: 7, font: :times],
        else: []
    end

    pdf =
      PDF.new(compress: false, theme: [colors: [warn: "#00FF00"]])
      |> PDF.table(
        [{"A", :auto}, {"B", :auto}],
        rows,
        [cell_style: style, footer: ["F", 0]] ++ @opts
      )
      |> PDF.render()

    assert_received {"x", 1, 1}
    assert_received {-42, 1, 2}
    assert_received {12, 2, 2}
    refute_received {_, _, _}
    assert pdf =~ "0.0 1.0 0.0 rg"
    assert pdf =~ "0.0 0.0 1.0 rg"
    assert pdf =~ "/Times-Roman"
    assert count(pdf, shown("-42")) == 1
  end

  test "conditional styles reject bad callbacks, unknown keys and structural edits" do
    for bad <- [
          nil,
          fn _ -> [] end,
          fn _, _, _ -> :red end,
          fn _, _, _ -> [rowspan: 2] end,
          fn _, _, _ -> [font: :unknown] end,
          fn _, _, _ -> [padding: -1] end
        ] do
      assert_raise ArgumentError, fn ->
        PDF.table(PDF.new(), [{"A", 60}], [[1]], cell_style: bad)
      end
    end
  end

  test "a new group moves with its first row and repeats only on continuations" do
    rows = [
      {:group, "North"},
      ["a", 1],
      ["b", 2],
      {:group, {"South", color: "#FFFFFF"}},
      ["c", 3],
      ["d", 4],
      ["e", 5]
    ]

    style = fn _, i, j ->
      send(self(), {i, j})
      []
    end

    pdf =
      PDF.new(size: {160, 90}, margin: 10, tagged: true, compress: false)
      |> PDF.table(
        [{"Key", :auto}, {"Amount", {:flex, 1}}],
        Stream.map(rows, & &1),
        [group_fill: "#135456", group_font: :times_bold, cell_style: style, footer: ["Total", 15]] ++
          @opts
      )
      |> PDF.render()

    assert count(pdf, "/Type /Page ") == 3
    assert count(pdf, shown("North")) == 1
    assert count(pdf, shown("South")) == 2
    assert count(pdf, shown("Total")) == 1
    assert count(pdf, "/Scope /Row /ColSpan 2") == 2
    assert count(pdf, "/Scope /Column") == 2
    for i <- 1..5, j <- 1..2, do: assert_received({^i, ^j})
    refute_received {_, _}
  end

  test "a group follows column labels across a split rowspan in continuous columns" do
    rows = [{:group, "Team"}, [{"one\ntwo\nthree", rowspan: 2}, 1], [2]]

    pdf =
      PDF.new(size: {300, 76}, margin: 10, compress: false)
      |> PDF.columns(2, fn doc -> PDF.table(doc, [{"Name", 60}, {"Id", 40}], rows, @opts) end)
      |> PDF.render()

    assert count(pdf, "/Type /Page ") == 1
    for word <- ~w(Name Team), do: assert(count(pdf, shown(word)) == 2)
    for word <- ~w(one two three), do: assert(count(pdf, shown(word)) == 1)
  end

  test "the section heading moves with both label rows and the first body fragment" do
    rows = [{:group, "North"}, ["first\nsecond\nthird\nfourth"]]

    pdf =
      PDF.new(size: {140, 84}, margin: 10, compress: false)
      |> PDF.space(30)
      |> PDF.table([{"Ref", 80}], rows, [heading: {"Sales", size: 10, leading: 10}] ++ @opts)
      |> PDF.render()

    assert count(pdf, "/Type /Page ") == 3
    assert count(pdf, shown("Sales")) == 1
    for word <- ~w(North Ref), do: assert(count(pdf, shown(word)) == 2)
    for word <- ~w(first second third fourth), do: assert(count(pdf, shown(word)) == 1)
  end

  test "rejects empty groups, spans crossing groups and groups leaving no room for data" do
    doc = PDF.new(size: {120, 60}, margin: 10)

    for rows <- [
          [{:group, "A"}],
          [{:group, "A"}, {:group, "B"}, [1]],
          [[{"a", rowspan: 2}], {:group, "B"}, []],
          [{:group, "A"}, [1]]
        ] do
      assert_raise ArgumentError, fn -> PDF.table(doc, [{"X", 60}], rows, @opts) end
    end
  end

  test "a nested table sizes an automatic column, aligns in a span and restores the cursor" do
    inner = PDF.nested_table([{"Part", :auto}, {"Qty", 36}], [["Lens", 1]], @opts)
    doc = PDF.new(size: {200, 150}, margin: 10, compress: false)

    result =
      PDF.table(
        doc,
        [{"A", :auto}, {"B", {:flex, 1}}],
        [[inner, 1], [{inner, colspan: 2, align: :right}]],
        @opts
      )

    assert PDF.remaining_height(result) == 52
    pdf = PDF.render(result)
    assert count(pdf, shown("Lens")) == 2
    assert pdf =~ "14 98 Td <4C656E73>"
    assert pdf =~ "126.0 66 Td <4C656E73>"
  end

  test "inner text splits inside a spanning outer cell without duplicating finished cells" do
    words = ~w(apple orange pear kiwi fig grape banana)
    inner = PDF.nested_table([{"Fruit", 48}], [[Enum.join(words, "\n")]], @opts)
    rows = [[{inner, rowspan: 2}, "start"], ["end"]]

    pdf =
      PDF.new(size: {180, 90}, margin: 10, compress: false)
      |> PDF.table([{"Box", 70}, {"Ref", 60}], rows, @opts)
      |> PDF.render()

    assert count(pdf, "/Type /Page ") >= 2
    assert count(pdf, shown("Fruit")) == count(pdf, "/Type /Page ")
    for word <- ["start", "end" | words], do: assert(count(pdf, shown(word)) == 1)
  end

  test "inner tables reject unsupported positions, recursion, oversized input and impossible dimensions" do
    cols = [{"Item", 60}]
    inner = PDF.nested_table(cols, [[1]], @opts)
    doc = PDF.new()
    assert_raise ArgumentError, fn -> PDF.nested_table(cols, [], heading: "X") end

    for {columns, rows} <- [{[], []}, {cols, :bad}] do
      assert_raise ArgumentError, fn -> PDF.nested_table(columns, rows) end
    end

    assert_raise ArgumentError, ~r/outer body/, fn -> PDF.table(doc, [{inner, 100}], []) end
    assert_raise ArgumentError, ~r/column widths/, fn -> PDF.table(doc, cols, [[inner]]) end

    assert_raise ArgumentError, ~r/room for nested/, fn ->
      PDF.table(PDF.new(size: {140, 60}, margin: 10), [{"X", 90}], [[inner]], @opts)
    end

    for {rows, message} <- [
          {[[inner]], ~r/outer body/},
          {[{:group, "A"}, [1]], ~r/outer table/},
          {Stream.cycle([[1]]), ~r/1000/}
        ] do
      assert_raise ArgumentError, message, fn ->
        PDF.table(doc, [{"X", 100}], [[PDF.nested_table(cols, rows)]])
      end
    end
  end

  @tag :tmp_dir
  test "a late invalid group preserves the streaming destination", %{tmp_dir: dir} do
    path = Path.join(dir, "report.pdf")
    File.write!(path, "original")
    rows = Stream.concat(Stream.map(1..100, &[&1]), [{:group, "Empty"}])

    assert_raise ArgumentError, ~r/group header/, fn ->
      PDF.write_stream!(path, &PDF.table(&1, [{"A", 60}], rows))
    end

    assert File.read!(path) == "original"
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers preserve nested structure, links, group labels and conditional colors", %{
    tmp_dir: dir
  } do
    opts = [size: {220, 110}, margin: 10, tagged: true]

    build = fn doc ->
      rows =
        Stream.map(1..5, fn n ->
          send(self(), :inner_row)
          label = if n == 4, do: [{"Part4", link: "https://example.org"}], else: "Part#{n}"
          [label, -n]
        end)

      style = fn
        value, _, 2 when value < 0 -> [color: "#FF0000"]
        _, _, _ -> []
      end

      inner =
        PDF.nested_table(
          [{"Part", :auto}, {"Net", {:flex, 1}}],
          rows,
          [cell_style: style, footer: ["Sum", -15]] ++ @opts
        )

      source =
        Stream.map([{:group, "West"}, ["A", inner]], fn row ->
          send(self(), :outer_row)
          row
        end)

      PDF.table(doc, [{"Ref", 60}, {"Details", {:flex, 1}}], source, @opts)
    end

    paths = [Path.join(dir, "buffered.pdf"), Path.join(dir, "stream.pdf")]
    PDF.write!(hd(paths), build.(PDF.new(opts)))
    PDF.write_stream!(List.last(paths), opts, build)
    for _ <- 1..10, do: assert_received(:inner_row)
    for _ <- 1..4, do: assert_received(:outer_row)
    refute_received :inner_row
    refute_received :outer_row

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_table_features.py") | paths],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end
end
