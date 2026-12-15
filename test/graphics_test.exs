defmodule Scribex.GraphicsTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @linear {:linear, {10, 70}, {90, 70}, ["#FF0000", {0, 255, 0}, "#0000FF"]}
  @radial {:radial, {130, 90, 0}, {130, 90, 30}, ["#000000", "#FFFFFF"]}

  test "transform callbacks compose, preserve flow and accept the keyword form" do
    doc = PDF.new(compress: false) |> PDF.space(12)

    draw = fn page ->
      PDF.transform(page, [scale: {-1, 2}], fn inner ->
        PDF.text(inner, 10, 20, "label", opacity: 0.4)
      end)
    end

    opts = [origin: {30, 20}, rotate: -30, translate: {10, 20}]
    transformed = PDF.transform(doc, opts, draw)
    assert transformed == PDF.transform(doc, opts ++ [do: draw])
    assert PDF.remaining_height(transformed) == PDF.remaining_height(doc)
    pdf = PDF.render(transformed)
    assert length(:binary.matches(pdf, " cm ")) == 2
    assert pdf =~ "/ca 0.4 /CA 0.4"
    assert pdf =~ "/GS1 gs "
  end

  test "circles and circular ellipses are equivalent and gradient resources are shared" do
    doc = PDF.new(compress: false)
    assert PDF.circle(doc, 20, 10, 5) == PDF.ellipse(doc, 20, 10, 5, 5)

    draw = fn page ->
      page
      |> PDF.rounded_rect(10, 70, 80, 40, 12, fill: @linear, opacity: 0.5)
      |> PDF.path([{:move_to, 10, 70}, {:line_to, 85, 90}, {:line_to, 10, 95}, :close],
        fill: @linear,
        opacity: 0.5,
        stroke: "#000000",
        dash: {3, 1}
      )
    end

    pdf = doc |> draw.() |> PDF.add_page() |> draw.() |> PDF.render()
    assert length(:binary.matches(pdf, "/ShadingType 2")) == 1
    assert length(:binary.matches(pdf, "/Type /ExtGState")) == 1
    assert length(:binary.matches(pdf, "/Sh1 sh")) == 4
    assert pdf =~ "/Bounds [0.5]"
    assert pdf =~ "[3 1] 0 d "
  end

  test "drawing scopes require the supplied page and positioned drawing only" do
    doc = PDF.new()

    for draw <- [&PDF.add_page/1, &PDF.paragraph(&1, "flow"), fn _ -> doc end, fn _ -> nil end] do
      assert_raise ArgumentError, ~r/positioned/, fn -> PDF.transform(doc, [], draw) end

      assert_raise ArgumentError, ~r/positioned/, fn ->
        PDF.clip(doc, {:circle, 0, 0, 1}, draw)
      end
    end
  end

  test "invalid transforms, opacity, geometry and gradient definitions fail early" do
    doc = PDF.new()

    for opts <- [[scale: {0, 2}], [scale: 0], [translate: :no], [origin: {2}], [rotate: :bad]] do
      assert_raise ArgumentError, fn -> PDF.transform(doc, opts, & &1) end
    end

    for opts <- [[opacity: -0.5], [fill_opacity: 1.1], [stroke_opacity: nil]] do
      assert_raise ArgumentError, fn -> PDF.rect(doc, 0, 0, 10, 10, opts) end
    end

    for fill <- [
          {:linear, {1, 1}, {1, 1}, ["#FF0000", "#FFFFFF"]},
          {:linear, {1, 1}, {1, 2}, ["#FF0000"]},
          {:radial, {0, 0, -1}, {1, 2, 3}, ["#FF0000", "#FFFFFF"]},
          {:radial, {0, 0, 0}, {1, 2, 0}, ["#FF0000", "#FFFFFF"]}
        ] do
      assert_raise ArgumentError, fn -> PDF.circle(doc, 10, 10, 4, fill: fill) end
    end

    assert_raise ArgumentError, fn -> PDF.rounded_rect(doc, 0, 0, 10, 30, 6) end
    assert_raise ArgumentError, fn -> PDF.ellipse(doc, 0, 0, 3, 0) end
    assert_raise ArgumentError, fn -> PDF.clip(doc, {:rect, 0, 0, -1, 1}, & &1) end
  end

  @tag :tmp_dir
  test "a rejected page break in a scope cannot flush a streaming page", %{tmp_dir: dir} do
    path = Path.join(dir, "scope.pdf")

    PDF.write_stream!(path, fn page ->
      assert_raise ArgumentError, fn -> PDF.transform(page, [rotate: 90], &PDF.add_page/1) end
      PDF.paragraph(page, "ok")
    end)

    assert File.read!(path) =~ "/Count 1 "
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers render clipped and transformed artwork, gradients and opacity", %{
    tmp_dir: dir
  } do
    header = fn page, x, y ->
      PDF.rect(page, x, y, 180, 10,
        fill: {:linear, {0, 0}, {180, 0}, ["#000000", "#FFFFFF"]},
        opacity: 0.5
      )
    end

    opts = [size: {180, 150}, margin: 0, header: {10, header}]
    build = fn doc -> doc |> artwork() |> PDF.add_page() |> artwork() end
    buffered = Path.join(dir, "buffered.pdf")
    streamed = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(streamed, opts, build)

    {output, status} =
      System.cmd(
        "python3",
        [Path.join(__DIR__, "read_graphics.py"), buffered, streamed],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end

  defp artwork(doc) do
    triangle = [{:move_to, 10, 20}, {:line_to, 50, 20}, {:line_to, 10, 60}, :close]

    doc
    |> PDF.clip(triangle, fn page ->
      PDF.clip(page, {:rect, 10, 20, 25, 40}, &PDF.rect(&1, 0, 10, 60, 55, fill: "#FF0000"))
    end)
    |> PDF.transform(
      [origin: {80, 20}, scale: {2, 1}, rotate: 90, translate: {10, 10}],
      fn page ->
        PDF.rect(page, 80, 20, 10, 10, fill: "#0000FF")
      end
    )
    |> PDF.rect(110, 20, 40, 30,
      fill: "#FF0000",
      stroke: "#000000",
      line_width: 6,
      fill_opacity: 0.5,
      stroke_opacity: 0.25
    )
    |> PDF.keep_together(fn group ->
      PDF.flow_block(group, 110, fn page, _, _ ->
        page
        |> PDF.rounded_rect(10, 70, 80, 40, 12, fill: @linear, stroke: "#000000", line_width: 2)
        |> PDF.ellipse(130, 90, 32, 18, fill: @radial)
      end)
    end)
    |> PDF.line(10, 130, 90, 130, width: 6, color: "#000000", opacity: 0.5)
    |> PDF.rect(110, 125, 40, 10, fill: "#000000")
  end
end
