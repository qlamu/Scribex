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
end
