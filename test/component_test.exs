defmodule Scribex.ComponentTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  defp count(bytes, name), do: length(:binary.matches(bytes, name))

  test "a component draws once and every placement references the same form" do
    doc =
      PDF.new(size: {200, 150}, margin: 20, compress: false)
      |> PDF.register_component(:label, {50, 20}, fn canvas ->
        send(self(), :drawn)
        assert PDF.content_width(canvas) == 50
        assert PDF.remaining_height(canvas) == 20
        PDF.text(canvas, 0, 14, "PAID")
      end)
      |> PDF.component(20, 20, :label)
      |> PDF.component(20, 40, :label, width: 100)
      |> PDF.add_page()
      |> PDF.component(30, 70, :label)

    assert PDF.remaining_height(doc) == 110
    pdf = PDF.render(doc)
    assert pdf == PDF.render(doc)
    assert_received :drawn
    refute_received :drawn
    assert count(pdf, "/Subtype /Form") == 1
    assert count(pdf, Base.encode16("PAID")) == 1
    assert count(pdf, "/Component1 Do") == 3
    assert pdf =~ "/BBox [0 0 50 20]"
    assert pdf =~ "2.0 0 0 2.0 20 70.0 cm /Component1 Do"
  end

  test "registration and placement reject invalid sizes, unknown keys and flow" do
    doc = PDF.register_component(PDF.new(), :mark, {10, 10}, & &1)
    assert_raise ArgumentError, fn -> PDF.register_component(doc, :mark, {1, 1}, & &1) end
    assert_raise ArgumentError, fn -> PDF.register_component(doc, :other, {0, 10}, & &1) end

    assert_raise ArgumentError, fn ->
      PDF.register_component(doc, :other, {20, 20}, &PDF.add_page/1)
    end

    assert_raise ArgumentError, fn ->
      PDF.register_component(doc, :other, {20, 20}, &PDF.paragraph(&1, "x"))
    end

    assert_raise ArgumentError, fn -> PDF.component(doc, 0, 0, :missing) end
    assert_raise ArgumentError, fn -> PDF.component(doc, 0, 0, :mark, width: -1) end
  end

  @tag :reader
  @tag :tmp_dir
  test "nested components share resources with the repeating header and both writers", %{
    tmp_dir: dir
  } do
    jpeg = File.read!(Path.join(__DIR__, "fixtures/swatch.jpg"))
    font = File.read!(Path.join(__DIR__, "fixtures/tiny-unicode.ttf"))

    opts = [
      size: {110, 90},
      margin: 0,
      header: {20, fn page, x, y -> PDF.component(page, x, y, :badge) end}
    ]

    build = fn doc ->
      doc
      |> PDF.register_font(:custom, font)
      |> PDF.register_component(:icon, {20, 10}, fn canvas ->
        canvas
        |> PDF.rect(-10, -5, 40, 20, fill: "#FF0000")
        |> PDF.rect(0, 0, 20, 5, fill: "#00FF00", opacity: 0.5)
        |> PDF.rect(0, 5, 20, 5, fill: {:linear, {0, 5}, {20, 5}, ["#000000", "#0000FF"]})
      end)
      |> PDF.register_component(:badge, {40, 20}, fn canvas ->
        canvas
        |> PDF.component(2, 3, :icon)
        |> PDF.image(25, 1, jpeg, 10)
        |> PDF.text(25, 18, "Α", font: :custom, size: 9)
      end)
      |> draw_body()
      |> PDF.add_page()
      |> draw_body()
    end

    buffered = Path.join(dir, "buffered.pdf")
    streamed = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(streamed, opts, build)

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_components.py"), buffered, streamed],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end

  defp draw_body(doc) do
    doc
    |> PDF.space(10)
    |> PDF.flow_block(40, fn page, x, y -> PDF.component(page, x, y, :badge, width: 80) end)
    |> PDF.component(85, 50, :icon)
  end
end
