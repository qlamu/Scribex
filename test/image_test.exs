defmodule Scribex.ImageTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @jpeg File.read!(Path.join(__DIR__, "fixtures/swatch.jpg"))

  defp page, do: PDF.new(size: {200, 200}, margin: 0, compress: false)

  defp render(opts) do
    page() |> PDF.image(20, 30, @jpeg, 80, opts) |> PDF.render()
  end

  defp app1(data), do: <<0xFF, 0xE1, byte_size(data) + 2::16, data::binary>>

  defp with_exif(tiff) do
    <<0xFF, 0xD8, tail::binary>> = @jpeg
    <<0xFF, 0xD8>> <> app1(<<"Exif", 0, 0, tiff::binary>>) <> tail
  end

  defp tiff(value),
    do: <<"MM", 42::16, 8::32, 1::16, 0x0112::16, 3::16, 1::32, value::16, 0::16, 0::32>>

  test "orientation is per placement and preserves JPEG bytes and the cursor across pages" do
    jpeg = with_exif(tiff(6))
    doc = page() |> PDF.space(15)
    original = PDF.image(doc, 20, 30, jpeg, 80)

    assert PDF.render(original) ==
             PDF.render(PDF.image(doc, 20, 30, jpeg, 80, exif_orientation: false))

    assert render([]) == render(exif_orientation: true)

    rotated = PDF.image(original, 20, 30, jpeg, 80, exif_orientation: true)
    assert PDF.remaining_height(rotated) == PDF.remaining_height(doc)
    pdf = rotated |> PDF.add_page(size: {200, 300}) |> PDF.image(20, 30, jpeg, 80) |> PDF.render()
    assert pdf =~ "80 0 0 40.0 20 130.0 cm /Im1 Do"
    assert pdf =~ "0 -160.0 80 0 20 170.0 cm /Im1 Do"
    assert pdf =~ "80 0 0 40.0 20 230.0 cm /Im1 Do"
    assert length(:binary.matches(pdf, jpeg)) == 1
    assert length(:binary.matches(pdf, "/Subtype /Image /Width 16 /Height 8")) == 1
  end

  test "little-endian, offset directories and unrelated APP1 segments work before the first scan" do
    tiff =
      <<"II", 42::little-16, 12::little-32, 0::32, 2::little-16, 0x0100::little-16, 4::little-16,
        1::little-32, 16::little-32, 0x0112::little-16, 3::little-16, 1::little-32, 8::little-16,
        0::16, 0::32>>

    metadata = app1("unrelated") <> app1(<<"Exif", 0, 0, tiff::binary>>)
    scan = <<0xFF, 0xDA>>
    jpeg = :binary.replace(@jpeg, scan, metadata <> scan)
    assert Scribex.JPEG.info!(jpeg).orientation == 8

    pdf =
      page()
      |> PDF.image(20, 30, jpeg, 80, height: 80, align: :right, exif_orientation: true)
      |> PDF.render()

    assert pdf =~ "0 80 -40.0 0 100.0 90 cm"
    assert Scribex.JPEG.info!(:binary.replace(@jpeg, scan, scan <> metadata)).orientation == 1
  end

  test "unusable EXIF, thumbnail directories and out-of-bounds offsets leave pixels as stored" do
    valid = tiff(6)
    <<_::binary-size(8), directory::binary>> = valid

    for data <-
          [
            "",
            <<"MM", 41::16, 8::32, directory::binary>>,
            <<"II", 42::little-16, 0xFFFFFFFF::32>>,
            <<"MM", 42::16, 8::32, 0::16, 14::32, directory::binary>>,
            <<"MM", 42::16, 8::32, 65_535::16, directory::binary>>,
            <<"MM", 42::16, 8::32, 1::16, 0x0112::16, 4::16, 1::32, 6::16, 0::48>>,
            <<"MM", 42::16, 8::32, 1::16, 0x0112::16, 3::16, 2::32, 6::16, 0::48>>,
            tiff(0),
            tiff(9)
          ] ++ for(size <- 0..(byte_size(valid) - 1), do: binary_part(valid, 0, size)) do
      bytes = with_exif(data)

      assert PDF.render(PDF.image(page(), 0, 0, bytes, 80, exif_orientation: true)) ==
               PDF.render(PDF.image(page(), 0, 0, bytes, 80))
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "all eight orientations match independent JPEG and transparent PNG crops", %{tmp_dir: dir} do
    script = Path.join(__DIR__, "read_orientation.py")
    {out, status} = System.cmd("python3", [script, dir], stderr_to_stdout: true)
    assert status == 0, out

    build = fn doc ->
      doc
      |> orientation_grid(dir, "jpg")
      |> PDF.add_page()
      |> orientation_grid(dir, "png")
    end

    opts = [size: {448, 896}, margin: 0]
    buffered = Path.join(dir, "buffered.pdf")
    streamed = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(streamed, opts, build)
    {:ok, chunks} = PDF.stream_to([], fn chunks, data -> {:ok, [data | chunks]} end, opts, build)
    assert IO.iodata_to_binary(Enum.reverse(chunks)) == File.read!(streamed)

    {out, status} =
      System.cmd("python3", [script, dir, buffered, streamed], stderr_to_stdout: true)

    assert status == 0, out
  end

  defp orientation_grid(doc, dir, ext) do
    Enum.reduce(1..8, doc, fn n, doc ->
      image = File.read!(Path.join(dir, "#{n}.#{ext}"))
      y = 8 + (n - 1) * 112
      fit = [height: 96, exif_orientation: true]
      crop = [fit: :cover, radius: 24] ++ fit

      doc
      |> PDF.image(8, y, image, 96, height: 96)
      |> PDF.image(120, y, image, 96, [align: :right, valign: :top] ++ fit)
      |> PDF.image(232, y, image, 96, [align: :left, valign: :top] ++ crop)
      |> PDF.image(344, y, image, 96, [align: :right, valign: :bottom] ++ crop)
    end)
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
          [exif_orientation: :auto],
          [exif_orientation: nil],
          [exif_orientation: true, exif_orientation: false],
          [crop: true],
          [height: 1, height: 2],
          :cover
        ] do
      error = assert_raise ArgumentError, fn -> PDF.image(page(), 0, 0, "invalid", 50, opts) end
      refute error.message =~ "image bytes"
    end
  end
end
