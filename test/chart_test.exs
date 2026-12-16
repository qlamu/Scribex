defmodule Scribex.ChartTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @box [width: 240, height: 140]
  @data [{"Jan", 2}, {"Feb", 0}, {"Mar", 6}]
  @series [{"East", [1, -2, 0]}, {"West", [0.5, 1, 3]}]
  @theme [
    colors: [east: "#FF0000", west: {0, 0, 255}, rule: "#888888"],
    styles: [key: [font: :courier, size: 8, color: :rule]]
  ]

  defp encoded(text), do: "<#{Base.encode16(text)}> Tj"

  defp render(type, data, opts \\ []) do
    PDF.new(theme: @theme, compress: false)
    |> PDF.chart(10, 20, type, data, Keyword.merge(@box, opts))
    |> PDF.render()
  end

  test "positioned charts use named colors, text styles and searchable text" do
    for type <- [:bar, :line, :area, :pie, :donut] do
      doc = PDF.new(theme: @theme, compress: false) |> PDF.space(24)
      drawn = PDF.chart(doc, 10, 20, type, @data, @box ++ [style: :key, colors: [:east, :west]])
      assert PDF.remaining_height(doc) == PDF.remaining_height(drawn)
      pdf = PDF.render(drawn)
      assert pdf == render(type, @data, style: :key, colors: ["#FF0000", "#0000FF"])
      assert pdf =~ "/Courier"
      assert pdf =~ encoded("Jan")
      assert pdf =~ encoded("Feb")
      assert pdf =~ "1.0 0.0 0.0 rg"
      refute pdf =~ "/Subtype /Image"

      if type in [:pie, :donut] do
        assert pdf =~ encoded("25%")
        assert pdf =~ encoded("75%")
        refute pdf =~ encoded("0%")
      end
    end
  end

  test "named series share a zero baseline and a measured wrapping legend" do
    for type <- [:bar, :line, :area] do
      opts = [categories: ~w(A B C), colors: [:east, :west], grid_color: :rule, width: 76]
      pdf = render(type, @series, opts)
      for text <- ~w(East West A B C -2 0 3), do: assert(pdf =~ encoded(text))
      assert pdf =~ "0.53333 0.53333 0.53333 RG"
      assert pdf =~ "0.0 0.0 1.0 rg"
      if type == :area, do: assert(length(:binary.matches(pdf, "/Type /ExtGState")) == 1)
      plain = render(type, @series, opts ++ [labels: false, axes: false, legend: false])
      refute plain =~ " BT "
    end
  end

  test "small values, all zero, single points and dense categories" do
    assert render(:area, [{"A", 220}, {"B", 480}]) =~ encoded("500")
    assert render(:line, [{"A", 0.5}]) =~ encoded("0.1")
    assert render(:area, [{"A", -1.0e-12}]) =~ encoded("-0.000000000001")
    assert render(:bar, [{"A", 0}]) =~ encoded("0")
    assert render(:line, [{"A", 0}]) =~ " c "
    assert render(:donut, [{"A", 1}]) =~ encoded("100%")
    data = for i <- 1..100, do: {"Month #{i}", i}
    pdf = render(:line, data)
    assert pdf =~ encoded("Month 1")
    refute pdf =~ encoded("Month 2")
    assert length(:binary.matches(pdf, " l ")) >= 99
  end

  test "rejects malformed, oversized and incompatible inputs" do
    for {type, data, opts} <- [
          {:scatter, @data, []},
          {:bar, [], []},
          {:bar, [1], []},
          {:line, [{"A", "1"}], []},
          {:line, [{<<255>>, 2}], []},
          {:line, [{"a\nb", 3}], []},
          {:bar, [{String.duplicate("x", 129), 3}], []},
          {:area, [{"A", 1.0e300}], []},
          {:bar, List.duplicate({"A", 1}, 1025), []},
          {:pie, [{"A", 0}], []},
          {:donut, [{"A", -1}], []},
          {:pie, @data, [axes: false]},
          {:pie, @series, [categories: ~w(A B C)]},
          {:bar, @series, [categories: ~w(A B)]},
          {:line, @series, [categories: nil]},
          {:line, @data, [legend: true]},
          {:bar, @data, [axes: nil]},
          {:bar, @data, [labels: 1]},
          {:bar, @data, [colors: []]},
          {:bar, @data, [colors: [:east, :missing]]},
          {:bar, @data, [grid_color: "bad"]},
          {:bar, @data, [style: :unknown]},
          {:bar, @data, [width: 0]},
          {:line, @data, [height: 8]},
          {:pie, @data, [width: 8]},
          {:pie, @data, [height: 22]},
          {:line, @data, [other: true]}
        ] do
      assert_raise ArgumentError, fn -> render(type, data, opts) end
    end

    for opts <- [:invalid, [], [height: 80], @box ++ @box] do
      assert_raise ArgumentError, fn -> PDF.chart(PDF.new(), 0, 0, :bar, @data, opts) end
    end
  end

  @tag :tmp_dir
  test "failure after a flushed page preserves the original destination", %{tmp_dir: dir} do
    path = Path.join(dir, "original.pdf")
    File.write!(path, "original")

    assert_raise ArgumentError, ~r/positive total/, fn ->
      PDF.write_stream!(path, fn doc ->
        doc
        |> PDF.chart(0, 0, :bar, @data, @box)
        |> PDF.add_page()
        |> PDF.chart(0, 0, :pie, [{"A", 0}], @box)
      end)
    end

    assert File.read!(path) == "original"
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers paint the same marks across a flow break and page resize", %{tmp_dir: dir} do
    opts = [size: {320, 220}, margin: 10, theme: @theme]

    build = fn doc ->
      box = [width: 100, height: 100, labels: false, colors: [:east, :west]]
      axes = [axes: false] ++ box
      slices = [legend: false] ++ box

      doc
      |> PDF.space(180)
      |> PDF.flow_block(200, fn page, x, y ->
        page
        |> PDF.chart(x, y, :bar, [{"A", 1}, {"B", -1}], axes)
        |> PDF.chart(x + 100, y, :line, [{"A", 1}, {"B", 1}], axes)
        |> PDF.chart(x + 200, y, :area, [{"A", 1}, {"B", 1}], axes)
        |> PDF.chart(x, y + 100, :pie, [{"A", 1}, {"B", 1}], slices)
        |> PDF.rect(x + 100, y + 100, 100, 100, fill: "#00FF00")
        |> PDF.chart(x + 100, y + 100, :donut, [{"A", 1}], slices)
        |> PDF.rect(x + 220, y + 120, 10, 10, fill: :west)
      end)
      |> PDF.add_page(size: {360, 240})
      |> PDF.chart(
        12,
        12,
        :bar,
        @series,
        @box ++ [categories: ~w(Jan Feb Mar), colors: [:east, :west]]
      )
    end

    buffered = Path.join(dir, "buffered.pdf")
    stream = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(stream, opts, build)

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_chart.py"), buffered, stream],
        stderr_to_stdout: true
      )

    assert status == 0, out
  end
end
