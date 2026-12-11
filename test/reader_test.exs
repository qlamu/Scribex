defmodule SimplePDF.ReaderTest do
  use ExUnit.Case, async: true
  alias SimplePDF, as: PDF

  @tag :reader
  @tag :tmp_dir
  test "an independent reader extracts aliases and page totals from compressed files", %{
    tmp_dir: dir
  } do
    font = File.read!(Path.join(__DIR__, "fixtures/tiny-unicode.ttf"))
    jpeg = File.read!(Path.join(__DIR__, "fixtures/swatch.jpg"))

    build = fn doc ->
      doc
      |> PDF.register_font(:custom, font)
      |> PDF.paragraph("AΑ", font: :custom)
      |> PDF.image(100, 100, jpeg, 40)
      |> PDF.add_page()
      |> PDF.paragraph("🚀", font: :custom)
      |> PDF.image(100, 100, jpeg, 40)
    end

    for mode <- [:buffered, :stream] do
      path = Path.join(dir, "#{mode}.pdf")

      case mode do
        :buffered -> PDF.write!(path, build.(PDF.new(page_numbers: true)))
        :stream -> PDF.write_stream!(path, [page_numbers: true], build)
      end

      {output, status} =
        System.cmd("python3", [Path.join(__DIR__, "read_pdf.py"), path], stderr_to_stdout: true)

      assert status == 0, output
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers repeat page regions around a three-page table", %{tmp_dir: dir} do
    font = File.read!(Path.join(__DIR__, "fixtures/tiny-unicode.ttf"))
    jpeg = File.read!(Path.join(__DIR__, "fixtures/swatch.jpg"))

    opts = [
      size: {200, 144},
      margin: 20,
      page_numbers: true,
      header:
        {20,
         fn page, x, y ->
           page |> PDF.text(x, y + 10, "Report") |> PDF.image(x + 80, y, jpeg, 20)
         end},
      footer: {24, fn page, x, y -> PDF.text(page, x, y + 10, "AΑ", font: :custom) end}
    ]

    build = fn doc ->
      doc
      |> PDF.register_font(:custom, font)
      |> PDF.table([{"Shipment", 150}], Enum.map(1..8, &["ID-#{&1}"]),
        size: 10,
        leading: 12,
        padding: 1.5
      )
    end

    buffered = Path.join(dir, "buffered.pdf")
    streamed = Path.join(dir, "streamed.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(streamed, opts, build)

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_page_regions.py"), buffered, streamed],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end
end
