defmodule Scribex.CMYKTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @cmyk File.read!(Path.join(__DIR__, "fixtures/cmyk.jpg"))
  @ycck File.read!(Path.join(__DIR__, "fixtures/ycck.jpg"))
  @rgb File.read!(Path.join(__DIR__, "fixtures/swatch.jpg"))
  @scan <<0xFF, 0xDA>>

  defp app14(transform), do: <<0xFF, 0xEE, 14::16, "Adobe", 100::16, 0::32, transform>>

  defp before_scan(bytes, data), do: :binary.replace(bytes, @scan, data <> @scan)

  test "Adobe ink channels are inverted once per shared image, without changing RGB" do
    for bytes <- [@cmyk, @ycck] do
      pdf =
        PDF.new()
        |> PDF.image(20, 20, bytes, 120)
        |> PDF.add_page()
        |> PDF.image(20, 20, bytes, 40, height: 40, fit: :cover)
        |> PDF.image(80, 20, @rgb, 40)
        |> PDF.render()

      assert length(:binary.matches(pdf, bytes)) == 1
      assert length(:binary.matches(pdf, "/Decode [1 0 1 0 1 0 1 0]")) == 1
      assert pdf =~ "/ColorSpace /DeviceCMYK /BitsPerComponent 8 /Filter /DCTDecode"
      assert pdf =~ "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode"
    end
  end

  test "Adobe metadata can follow both the frame and EXIF, up to the first scan" do
    tiff = <<"MM", 42::16, 8::32, 1::16, 0x0112::16, 3::16, 1::32, 6::16, 0::16, 0::32>>
    exif = <<0xFF, 0xE1, byte_size(tiff) + 8::16, "Exif", 0, 0, tiff::binary>>
    plain = :binary.replace(@cmyk, app14(0), "")
    bytes = before_scan(plain, exif <> app14(0))

    assert %{space: "DeviceCMYK", width: 64, height: 32, orientation: 6} =
             Scribex.JPEG.info!(bytes)

    assert_raise ArgumentError, ~r/APP14/, fn ->
      Scribex.JPEG.info!(before_scan(bytes, app14(2)))
    end

    assert Scribex.JPEG.info!(before_scan(@rgb, app14(1))).space == "DeviceRGB"
  end

  test "reject missing, malformed, duplicate or unsupported Adobe transforms" do
    for marker <- [
          "",
          <<0xFF, 0xEE, 7::16, "Adobe">>,
          <<0xFF, 0xEE, 14::16, "Other", 0::56>>,
          app14(1),
          app14(255),
          app14(0) <> app14(0),
          app14(2) <> app14(0)
        ] do
      bytes = :binary.replace(@cmyk, app14(0), marker)
      assert_raise ArgumentError, ~r/APP14/, fn -> PDF.image(PDF.new(), 0, 0, bytes, 40) end
    end

    [header, pixels] = :binary.split(@cmyk, @scan)
    plain = :binary.replace(header, app14(0), "")

    for bytes <- [
          plain <> @scan <> pixels <> app14(0) <> <<0xFF, 0xD9>>,
          header <> <<0xFF, 0xEE, 65_535::16, 0xFF, 0xD9>>,
          header <> <<0xFF, 0xDA, 2::16, 0xFF, 0xD9>>
        ] do
      assert_raise ArgumentError, ~r/JPEG/, fn -> PDF.image(PDF.new(), 0, 0, bytes, 40) end
    end
  end

  @tag :tmp_dir
  test "PDF/A rejects CMYK before placement and preserves a streaming destination", %{
    tmp_dir: dir
  } do
    path = Path.join(dir, "pass.pdf")
    File.write!(path, "original")

    for profile <- [:a2b, :a3b], bytes <- [@cmyk, @ycck] do
      opts = [pdfa: profile]

      build = fn doc ->
        doc |> PDF.image(0, 0, @rgb, 80) |> PDF.add_page() |> PDF.image(0, 0, bytes, 80)
      end

      assert_raise ArgumentError, ~r|PDF/A.*sRGB|, fn -> build.(PDF.new(opts)) end
      assert_raise ArgumentError, ~r|PDF/A.*sRGB|, fn -> PDF.write_stream!(path, opts, build) end
      assert File.read!(path) == "original"
      assert File.ls!(dir) == ["pass.pdf"]
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "CMYK and YCCK ink swatches match independently drawn colors", %{tmp_dir: dir} do
    buffered = Path.join(dir, "buffered.pdf")
    streamed = Path.join(dir, "stream.pdf")
    opts = [size: {256, 256}, margin: 0]
    build = fn doc -> doc |> PDF.image(0, 0, @cmyk, 256) |> PDF.image(0, 128, @ycck, 256) end
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(streamed, opts, build)
    {:ok, chunks} = PDF.stream_to([], fn chunks, data -> {:ok, [data | chunks]} end, opts, build)
    assert IO.iodata_to_binary(Enum.reverse(chunks)) == File.read!(streamed)

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_cmyk.py"), buffered, streamed],
        stderr_to_stdout: true
      )

    assert status == 0, out
  end
end
