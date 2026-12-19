defmodule Scribex.ImageTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @jpeg File.read!(Path.join(__DIR__, "fixtures/swatch.jpg"))

  defp page, do: PDF.new(size: {200, 200}, margin: 0, compress: false)

  defp render(opts) do
    page() |> PDF.image(20, 30, @jpeg, 80, opts) |> PDF.render()
  end

  test "width alone retains the original placement and leaves the cursor in place" do
    doc = page() |> PDF.space(15)
    placed = PDF.image(doc, 20, 30, @jpeg, 80)
    assert PDF.render(placed) == PDF.render(PDF.image(doc, 20, 30, @jpeg, 80, []))
    assert PDF.render(placed) =~ "q 80 0 0 40.0 20 130.0 cm /Im1 Do Q"
    rounded = PDF.image(placed, 50, 20, @jpeg, 80, height: 80, fit: :cover, radius: 8)
    assert PDF.remaining_height(rounded) == PDF.remaining_height(doc)
    assert length(:binary.matches(PDF.render(rounded), "/Subtype /Image")) == 1
  end

  test "contain centers by default and aligns within either axis" do
    assert render(height: 80) =~ "80 0 0 40.0 20 110.0 cm"
    assert render(height: 80, valign: :top) =~ "80 0 0 40.0 20 130.0 cm"
    assert render(height: 80, valign: :bottom) =~ "80 0 0 40.0 20 90.0 cm"
    assert render(height: 20, fit: :contain) =~ "40.0 0 0 20 40.0 150 cm"
    assert render(height: 20, align: :left) =~ "40.0 0 0 20 20 150 cm"
    assert render(height: 20, align: :right) =~ "40.0 0 0 20 60.0 150 cm"
  end

  test "cover clips the frame and aligns the overflow on either axis" do
    assert render(height: 80, fit: :cover) =~ "20 90 80 80 re W n 160.0 0 0 80 -20.0 90 cm"
    assert render(height: 80, fit: :cover, align: :left) =~ "160.0 0 0 80 20 90 cm"
    assert render(height: 80, fit: :cover, align: :right) =~ "160.0 0 0 80 -60.0 90 cm"
    assert render(height: 20, fit: :cover) =~ "20 150 80 20 re W n 80 0 0 40.0 20 140.0 cm"
    assert render(height: 20, fit: :cover, valign: :top) =~ "80 0 0 40.0 20 130.0 cm"
    assert render(height: 20, fit: :cover, valign: :bottom) =~ "80 0 0 40.0 20 150.0 cm"
  end

  test "radius accepts theme spacing and is capped at half the shorter visible side" do
    themed =
      PDF.new(size: {200, 200}, margin: 0, compress: false, theme: [spacing: [round: 20]])
      |> PDF.image(20, 30, @jpeg, 80, radius: :round)
      |> PDF.render()

    assert themed == render(radius: 20)
    assert render(radius: 90) == render(radius: 20.0)
    assert render(height: 80, radius: 90) == render(height: 80, radius: 20.0)

    assert render(height: 20, fit: :cover, radius: 90) ==
             render(height: 20, fit: :cover, radius: 10.0)
  end

  test "JPEG marker fill, frame dimensions and truncated segments" do
    <<0xFF, 0xD8, rest::binary>> = @jpeg
    padded = <<0xFF, 0xD8>> <> :binary.copy(<<0xFF>>, 4096) <> rest
    assert Scribex.JPEG.info!(padded) == Scribex.JPEG.info!(@jpeg)

    # A grayscale frame has exactly three component bytes after the count.
    frame = fn h, w, component ->
      <<0xFF, 0xD8, 0xFF, 0xC0, 11::16, 8, h::16, w::16, 1, component::binary, 0xFF, 0xD9>>
    end

    component = <<1, 0x11, 0>>
    assert %{width: 65_535, height: 1} = Scribex.JPEG.info!(frame.(1, 65_535, component))

    for invalid <- [
          binary_part(@jpeg, 0, byte_size(@jpeg) - 1),
          <<0xFF, 0xD8, 0xFF, 0xE0, 1::16, 0xFF, 0xD9>>,
          <<0xFF, 0xD8, 0xFF, 0xE0, 65_535::16, 0xFF, 0xD9>>,
          frame.(0, 1, component),
          frame.(1, 0, component),
          frame.(1, 1, <<1>>)
        ] do
      assert_raise ArgumentError, ~r/JPEG/, fn -> PDF.image(page(), 0, 0, invalid, 20) end
    end
  end

  test "invalid placement options raise before image decoding" do
    for opts <- [
          [height: 0],
          [height: nil],
          [height: -10],
          [height: 20, fit: :stretch],
          [height: 20, align: :middle],
          [height: 20, valign: :center],
          [fit: :cover],
          [align: :left],
          [valign: :top],
          [radius: -1],
          [radius: :unknown],
          [radius: "5"],
          [crop: true],
          [height: 1, height: 2],
          :cover
        ] do
      error = assert_raise ArgumentError, fn -> PDF.image(page(), 0, 0, "invalid", 50, opts) end
      refute error.message =~ "image bytes"
    end
  end
end
