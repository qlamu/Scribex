defmodule Scribex.WriterMatrixTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @profiles [
    plain: [],
    tagged: [tagged: true],
    archive: [pdfa: :a2b],
    tagged_archive: [pdfa: :a2b, tagged: true],
    accessible: [pdfua: :ua1]
  ]
  @options [
    title: "Type samples",
    lang: "en",
    size: {240, 140},
    margin: 24,
    page_numbers: [font: :body]
  ]
  @body File.read!(Path.expand("../examples/DejaVuSans-subset.ttf", __DIR__))
  @sample File.read!(Path.expand("../examples/NotoSansDevanagari-subset.ttf", __DIR__))

  defp report(doc, shaping, break) do
    first =
      doc
      |> PDF.register_font(:body, @body)
      |> PDF.register_font(:sample, @sample, shaping: shaping)
      |> PDF.paragraph("First sample", font: :body, tag: :h1)
      |> PDF.paragraph("क्षि", font: :sample, direction: :auto, size: 20)

    next =
      case break do
        :explicit -> PDF.add_page(first)
        :automatic -> PDF.space(first, PDF.remaining_height(first) - 1)
      end

    next
    |> PDF.paragraph("Second sample", font: :body, tag: :h2)
    |> PDF.paragraph("शक्ति", font: :sample, direction: :auto, size: 20)
  end

  @tag :reader
  @tag :tmp_dir
  test "profiles preserve text, reading order and pixels across writers and breaks", %{
    tmp_dir: dir
  } do
    for {profile, options} <- @profiles,
        shaping <- [:basic, :opentype],
        break <- [:explicit, :automatic] do
      base = Path.join(dir, "#{profile}-#{shaping}-#{break}")
      opts = options ++ @options
      build = &report(&1, shaping, break)
      PDF.write!(base <> "-buffered.pdf", build.(PDF.new(opts)))
      PDF.write_stream!(base <> "-stream.pdf", opts, build)

      assert {:ok, chunks} =
               PDF.stream_to([], fn acc, data -> {:ok, [data | acc]} end, opts, build)

      File.write!(base <> "-direct.pdf", Enum.reverse(chunks))
      assert File.read!(base <> "-direct.pdf") == File.read!(base <> "-stream.pdf")
    end

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_writer_matrix.py"), dir],
        stderr_to_stdout: true
      )

    assert status == 0, out
  end

  @tag :tmp_dir
  test "incompatible profiles fail before starting either report", %{tmp_dir: dir} do
    path = Path.join(dir, "report.pdf")

    for {extra, message} <- [{[pdfa: :a2b], ~r/cannot combine/}, {[tagged: false], ~r/tagging/}] do
      opts = [pdfua: :ua1] ++ extra ++ @options
      assert_raise ArgumentError, message, fn -> PDF.new(opts) end

      assert_raise ArgumentError, message, fn ->
        PDF.write_stream!(path, opts, fn _ -> flunk("unexpected build") end)
      end

      assert File.ls!(dir) == []
    end
  end

  @tag :tmp_dir
  test "a corrupt image on page two leaves the destination and directory intact", %{tmp_dir: dir} do
    path = Path.join(dir, "report.pdf")
    File.write!(path, "original")

    for {_, options} <- @profiles,
        {bytes, message} <- [{<<0xFF, 0xD8>>, ~r/JPEG/}, {<<137, "PNG\r\n", 26, 10>>, ~r/PNG/}] do
      opts = options ++ @options

      bad_image = &PDF.image(&1, 20, 70, bytes, 20)

      assert_raise ArgumentError, message, fn ->
        PDF.new(opts) |> report(:opentype, :automatic) |> bad_image.()
      end

      assert_raise ArgumentError, message, fn ->
        PDF.write_stream!(path, opts, fn doc ->
          second = report(doc, :opentype, :automatic)
          # Prove the first page reached disk before introducing the failure.
          [temp] = File.ls!(dir) -- ["report.pdf"]
          assert File.read!(Path.join(dir, temp)) =~ "endstream"
          bad_image.(second)
        end)
      end

      assert File.read!(path) == "original"
      assert File.ls!(dir) == ["report.pdf"]
    end
  end
end
