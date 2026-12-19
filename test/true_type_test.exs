defmodule Scribex.TrueTypeTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @font File.read!(Path.join(__DIR__, "fixtures/tiny-bmp.ttf"))
  @unicode File.read!(Path.join(__DIR__, "fixtures/tiny-unicode.ttf"))

  defp replace(data, offset, bytes) do
    <<prefix::binary-size(^offset), _::binary-size(byte_size(^bytes)), tail::binary>> = data
    prefix <> bytes <> tail
  end

  defp corrupt(font, tag, offset, bytes) do
    table = Scribex.TrueType.parse!(font).tables[tag]
    :binary.replace(font, table, replace(table, offset, bytes))
  end

  test "truncated directory, out-of-bounds tables and malformed headers fail at registration" do
    for bytes <- [
          binary_part(@font, 0, 12),
          binary_part(@font, 0, byte_size(@font) - 2),
          replace(@font, 20, <<0xFFFFFFFF::32>>),
          replace(@font, 24, <<0xFFFFFFFF::32>>),
          replace(@font, 12, "xxxx"),
          corrupt(@font, "head", 18, <<0::16>>),
          corrupt(@font, "hhea", 34, <<0::16>>),
          corrupt(@font, "maxp", 4, <<65_535::16>>),
          corrupt(@font, "name", 2, <<65_535::16>>),
          corrupt(@font, "cmap", 0, <<1::16>>),
          corrupt(@font, "cmap", 8, <<0xFFFFFFFF::32>>),
          # Format 4 segment count and format 12 group count, respectively.
          corrupt(@font, "cmap", 20 + 6, <<65_534::16>>),
          corrupt(@unicode, "cmap", 76 + 12, <<0xFFFFFFFF::32>>)
        ] do
      assert_raise ArgumentError, ~r/TrueType/, fn ->
        PDF.register_font(PDF.new(), :bad, bytes)
      end
    end
  end

  @tag :tmp_dir
  test "an out-of-range glyph offset fails during subsetting after a flush", %{tmp_dir: dir} do
    path = Path.join(dir, "report.pdf")
    File.write!(path, "original")
    bytes = corrupt(@font, "loca", 6, <<65_535::16>>)

    build = fn doc ->
      doc |> PDF.register_font(:bad, bytes) |> PDF.paragraph("A", font: :bad) |> PDF.add_page()
    end

    doc = build.(PDF.new())
    assert_raise ArgumentError, ~r/TrueType glyph offsets/, fn -> PDF.write!(path, doc) end

    assert_raise ArgumentError, ~r/TrueType glyph offsets/, fn ->
      PDF.write_stream!(path, build)
    end

    assert File.read!(path) == "original"
    assert File.ls!(dir) == ["report.pdf"]
  end
end
