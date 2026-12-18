defmodule Scribex.DrawingTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  test "closed vector paths use top-left coordinates and keep the flow cursor in place" do
    doc = PDF.new(size: {120, 80}, margin: 10, compress: false)

    drawn =
      doc
      |> PDF.circle(20, 15, 5, dash: {3, 1})
      |> PDF.polygon([{10, 20}, {40, 20}, {40, 50}, {8.5, 40}], fill: {255, 0, 0})
      |> PDF.rect(3, 4, 5, 6, stroke: {0, 0, 255}, fill: "#00FF00", dash: {2.5, 1})

    assert drawn.cursor == doc.cursor
    pdf = PDF.render(drawn)
    assert pdf =~ "[3 1] 0 d 20 70 m "
    assert length(:binary.matches(pdf, " c ")) == 4
    assert pdf =~ "20 70 c h S Q"
    assert pdf =~ "10 60 m 40 60 l 40 30 l 8.5 40 l h f Q"
    assert pdf =~ "[2.5 1] 0 d 3 70 5 6 re B Q"
  end

  test "hex and tuple colors render identically across shape and text options" do
    render = fn color ->
      PDF.new()
      |> PDF.circle(10, 10, 5, fill: color)
      |> PDF.line(0, 0, 20, 20, color: color)
      |> PDF.paragraph("color", color: color)
      |> PDF.table([{"Title", 80}], [["cell"]], header_fill: color)
      |> PDF.render()
    end

    assert render.({3, 87, 255}) == render.("#0357Ff")
  end

  test "paths keep independent subpaths in one styled drawing operation" do
    doc = PDF.new(size: {120, 80}, margin: 10, compress: false)

    commands = [
      {:move_to, 10, 20},
      {:line_to, 23.5, 40},
      {:move_to, 50, 20},
      {:curve_to, 52, 4, 76, 8, 80, 20},
      :close
    ]

    drawn = PDF.path(doc, commands, stroke: {0, 0, 0}, line_width: 2, dash: {4, 2})
    assert drawn.cursor == doc.cursor

    assert PDF.render(drawn) =~
             "2 w [4 2] 0 d 10 60 m 23.5 40 l 50 60 m 52 76 76 72 80 60 c h S Q"
  end

  test "paths reject missing starting points, invalid commands and nonnumeric coordinates" do
    for commands <- [
          [],
          [:close],
          [{:line_to, 1, 2}],
          [{:curve_to, 0, 0, 1, 1, 2, 2}],
          [{:move_to, 1, :bad}],
          [{:move_to, 0, 0}, :close | :invalid],
          [{:move_to, 0, 0}, {:line_to, 1}],
          [{:move_to, 0, 0}, {:curve_to, 0, 1, 2, :bad, 3, 4}],
          [{:move_to, 0, 0}, "S"]
        ] do
      assert_raise ArgumentError, fn -> PDF.path(PDF.new(), commands) end
    end
  end

  test "rejects invalid vertices, radii, dash lengths and color channels" do
    doc = PDF.new()

    for points <- [[], [{0, 0}, {1, 1}], [{0, 0}, {2, 0}, {:bad, 2}]] do
      assert_raise ArgumentError, fn -> PDF.polygon(doc, points) end
    end

    for radius <- [0, -2, :invalid] do
      assert_raise ArgumentError, fn -> PDF.circle(doc, 5, 5, radius) end
    end

    for dash <- [{0, 1}, {1, -1}, {1.0e-8, 1.0e-8}, [2, 3], :invalid] do
      assert_raise ArgumentError, fn -> PDF.line(doc, 1, 5, 9, 5, dash: dash) end
    end

    for color <- [{-1, 0, 0}, {0, 0, 256}, {0, 0.5, 0}] do
      assert_raise ArgumentError, fn -> PDF.circle(doc, 5, 5, 2, stroke: color) end
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers render identical pixels for paths and shape primitives", %{tmp_dir: dir} do
    opts = [size: {100, 130}, margin: 0]

    build = fn doc ->
      doc
      |> PDF.circle(20, 20, 12, fill: "#FF0000", stroke: {0, 0, 255}, line_width: 4)
      |> PDF.polygon([{45, 10}, {85, 10}, {45, 44}], fill: {0, 255, 0})
      |> PDF.line(10, 55, 90, 55, color: "#000000", width: 4, dash: {8, 4})
      |> PDF.line(10, 65, 90, 65, color: "#000000", width: 4)
      |> PDF.path([{:move_to, 10, 110}, {:line_to, 25, 85}, {:line_to, 40, 110}],
        stroke: "#000000",
        line_width: 4
      )
      |> PDF.path([{:move_to, 52, 115}, {:curve_to, 52, 75, 92, 75, 92, 115}, :close],
        fill: "#00FF00",
        stroke: "#0000FF",
        line_width: 4
      )
    end

    [buffered, streamed] =
      for mode <- [:buffered, :stream] do
        path = Path.join(dir, "#{mode}.pdf")

        case mode do
          :buffered -> PDF.write!(path, build.(PDF.new(opts)))
          :stream -> PDF.write_stream!(path, opts, build)
        end

        {raster, 0} = System.cmd("pdftoppm", ["-r", "72", "-singlefile", path])
        <<"P6\n100 130\n255\n", pixels::binary>> = raster
        pixels
      end

    assert buffered == streamed
    pixel = fn x, y -> binary_part(buffered, 3 * (100 * y + x), 3) end
    assert pixel.(20, 20) == <<255, 0, 0>>
    assert pixel.(20, 8) == <<0, 0, 255>>
    assert pixel.(8, 8) == <<255, 255, 255>>
    assert pixel.(50, 20) == <<0, 255, 0>>
    assert pixel.(80, 38) == <<255, 255, 255>>
    assert pixel.(13, 55) == <<0, 0, 0>>
    assert pixel.(19, 55) == <<255, 255, 255>>
    assert pixel.(24, 55) == <<0, 0, 0>>
    assert pixel.(19, 65) == <<0, 0, 0>>
    assert pixel.(25, 86) == <<0, 0, 0>>
    assert pixel.(25, 110) == <<255, 255, 255>>
    assert pixel.(72, 85) == <<0, 0, 255>>
    assert pixel.(72, 102) == <<0, 255, 0>>
    assert pixel.(72, 115) == <<0, 0, 255>>
    assert pixel.(54, 86) == <<255, 255, 255>>
  end
end
