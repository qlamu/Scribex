defmodule Scribex.PNGTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF
  alias Scribex.PNG

  defp chunk(name, data) do
    <<byte_size(data)::32, name::binary, data::binary, :erlang.crc32([name, data])::32>>
  end

  defp png(width, height, depth, type, raw, extra \\ []) do
    header = <<width::32, height::32, depth, type, 0, 0, 0>>
    <<first, rest::binary>> = :zlib.compress(raw)

    IO.iodata_to_binary([
      <<137, "PNG\r\n", 26, 10>>,
      chunk("IHDR", header),
      Enum.map(extra, fn {name, data} -> chunk(name, data) end),
      chunk("IDAT", <<first>>),
      chunk("IDAT", rest),
      chunk("IEND", <<>>)
    ])
  end

  defp planes(bytes) do
    image = PNG.info!(bytes)
    {:zlib.uncompress(image.data), image.mask && :zlib.uncompress(image.mask)}
  end

  test "eXIf before or after image data leaves the samples, mask and chunk checks intact" do
    raw = <<0, 10, 255, 20, 128>>
    tiff = <<"MM", 42::16, 8::32, 1::16, 0x0112::16, 3::16, 1::32, 5::16, 0::16, 0::32>>
    bytes = png(2, 1, 8, 4, raw)
    before_data = png(2, 1, 8, 4, raw, [{"eXIf", tiff}])
    ending = chunk("IEND", "")
    after_data = :binary.replace(bytes, ending, chunk("eXIf", tiff) <> ending)
    assert PNG.info!(before_data).orientation == 5
    assert PNG.info!(before_data) == PNG.info!(after_data)
    assert planes(before_data) == planes(bytes)
    assert PNG.info!(png(2, 1, 8, 4, raw, [{"eXIf", <<"MM">>}])) == PNG.info!(bytes)
    corrupt = :binary.replace(after_data, "MM", "II")
    assert_raise ArgumentError, ~r/checksum/, fn -> PNG.info!(corrupt) end
  end

  test "all five row filters reconstruct gray and alpha independently" do
    # Previous pixels (10,80) (30,50). Current pixels (20,40) (15,70).
    for {filter, bytes} <- [
          {0, <<20, 40, 15, 70>>},
          {1, <<20, 40, 251, 30>>},
          {2, <<10, 216, 241, 20>>},
          {3, <<15, 0, 246, 25>>},
          {4, <<10, 216, 241, 30>>}
        ] do
      raw = <<0, 10, 80, 30, 50, filter, bytes::binary>>
      assert planes(png(2, 2, 8, 4, raw)) == {<<10, 30, 20, 15>>, <<80, 50, 40, 70>>}
    end
  end

  test "packed grayscale and palette pixels exclude row padding and preserve transparency" do
    palette = <<255, 0, 0, 0, 255, 0, 0, 0, 255>>
    packed = <<0, 0b00011011, 0, 0b10010011>>

    assert planes(png(3, 2, 2, 3, packed, [{"PLTE", palette}, {"tRNS", <<0, 128>>}])) ==
             {<<0, 1, 2, 2, 1, 0>>, <<0, 128, 255, 255, 128, 0>>}

    assert planes(png(3, 2, 2, 0, packed, [{"tRNS", <<1::16>>}])) ==
             {<<0, 85, 170, 170, 85, 0>>, <<255, 0, 255, 255, 0, 255>>}

    for depth <- [1, 4, 8] do
      assert planes(png(1, 1, depth, 0, <<0, 255>>)) == {<<255>>, nil}
    end
  end

  test "16-bit transparency keys are compared before scaling color samples" do
    key = <<1000::16, 2000::16, 3000::16>>
    raw = <<0, key::binary, 1001::16, 2000::16, 3000::16>>
    assert planes(png(2, 1, 16, 2, raw, [{"tRNS", key}])) == {<<4, 8, 12, 4, 8, 12>>, <<0, 255>>}
    assert planes(png(1, 1, 16, 6, <<0, key::binary, 32_768::16>>)) == {<<4, 8, 12>>, <<128>>}
    assert planes(png(1, 1, 8, 6, <<0, 77, 88, 99, 255>>)) == {<<77, 88, 99>>, nil}
  end

  test "Adam7 passes restore pixel order and opacity across odd dimensions" do
    bytes = File.read!(Path.join(__DIR__, "fixtures/rgba-adam7.png"))
    rgb = for y <- 0..8, x <- 0..8, into: <<>>, do: <<255 - 13 * x, 17 * y, x + y>>
    alpha = for _y <- 0..8, x <- 0..8, into: <<>>, do: <<elem({0, 128, 255}, rem(x, 3))>>
    assert planes(bytes) == {rgb, alpha}
  end

  test "malformed chunks, scanlines and transparency raise at image placement" do
    valid = png(1, 1, 8, 0, <<0, 255>>)

    for invalid <- [
          binary_part(valid, 0, byte_size(valid) - 1),
          :binary.replace(valid, "IDAT", "JDAT"),
          png(1, 1, 8, 0, <<0>>),
          png(1, 1, 8, 0, <<0, 1, 2>>),
          png(1, 1, 8, 0, <<5, 0>>),
          png(1, 1, 8, 3, <<0, 0>>),
          png(1, 1, 8, 3, <<0, 1>>, [{"PLTE", <<255, 0, 0>>}]),
          png(1, 1, 8, 0, <<0, 0>>, [{"tRNS", <<256::16>>}])
        ] do
      assert_raise ArgumentError, ~r/PNG/, fn -> PDF.image(PDF.new(), 0, 0, invalid, 30) end
    end
  end

  test "chunk lengths and extreme dimensions are checked before building pixel rows" do
    valid = png(1, 1, 8, 0, <<0, 1>>)
    oversized = :binary.replace(valid, <<1::32, "IDAT">>, <<0xFFFFFFFF::32, "IDAT">>)

    for {invalid, reason} <- [
          {oversized, ~r/incomplete PNG chunk/},
          {png(0, 1, 8, 0, <<>>), ~r/PNG header/},
          {png(1, 0x80000000, 8, 0, <<>>), ~r/PNG header/},
          {png(0x7FFFFFFF, 1, 16, 6, <<>>), ~r/incomplete PNG scanlines/},
          {png(1, 0x7FFFFFFF, 1, 0, <<>>), ~r/incomplete PNG scanlines/},
          {png(1, 1, 8, 0, :binary.copy(<<0>>, 65_536)), ~r/exceeds declared dimensions/},
          {png(1, 1, 8, 0, <<0, 1>>, [{"tRNS", <<0::32>>}]), ~r/PNG transparent color/}
        ] do
      assert_raise ArgumentError, reason, fn -> PDF.image(PDF.new(), 0, 0, invalid, 20) end
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers composite and reuse transparent PNGs", %{tmp_dir: dir} do
    bytes = File.read!(Path.join(__DIR__, "fixtures/rgba-adam7.png"))
    palette = <<255, 0, 0, 0, 255, 0, 255, 255, 0>>
    indexed = png(3, 1, 2, 3, <<0, 0b00011000>>, [{"PLTE", palette}, {"tRNS", <<0, 128>>}])
    opts = [size: {120, 90}, margin: 0]

    paint = fn doc ->
      doc
      |> PDF.rect(0, 0, 120, 90, fill: "#0000FF")
      |> PDF.image(0, 0, bytes, 90)
      |> PDF.image(90, 0, indexed, 30)
    end

    build = fn doc ->
      doc
      |> paint.()
      |> PDF.add_page()
      |> PDF.rect(0, 0, 120, 90, fill: "#0000FF")
      |> PDF.image(10, 10, indexed, 30, height: 30, fit: :cover, align: :right, radius: 15)
      |> PDF.image(50, 10, indexed, 30, height: 30, fit: :cover)
      |> PDF.image(90, 10, indexed, 30, height: 30, fit: :cover, align: :left)
      |> PDF.image(10, 45, indexed, 90, height: 40, radius: 12)
      |> PDF.image(102, 72, bytes, 18)
    end

    for mode <- [:buffered, :stream] do
      path = Path.join(dir, "#{mode}.pdf")

      case mode do
        :buffered -> PDF.write!(path, build.(PDF.new(opts)))
        :stream -> PDF.write_stream!(path, opts, build)
      end

      {out, status} =
        System.cmd("python3", [Path.join(__DIR__, "read_png.py"), path], stderr_to_stdout: true)

      assert status == 0, out
    end
  end
end
