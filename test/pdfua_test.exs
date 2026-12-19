defmodule Scribex.PDFUATest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @font File.read!(Path.expand("../examples/DejaVuSans-subset.ttf", __DIR__))
  @opts [pdfua: :ua1, lang: "en", title: "Names & <addresses>", form_font: :body]

  test "radio buttons need no font, but all text and dropdown options require an embedded face" do
    doc = PDF.new(Keyword.delete(@opts, :form_font))
    pdf = doc |> PDF.radio_group(20, 20, "time", ["AM", "PM"]) |> PDF.render()
    refute pdf =~ "Helvetica"

    assert_raise ArgumentError, ~r/form_font/, fn ->
      PDF.select_field(doc, 20, 20, "city", ["Paris"])
    end

    assert_raise ArgumentError, ~r/form_font/, fn ->
      PDF.text_field(doc, 20, 20, "a", multiline: true)
    end

    assert_raise ArgumentError, ~r/label/, fn ->
      PDF.radio_group(doc, 20, 20, "r", ["a", "b"], label: " ")
    end

    doc = PDF.new(@opts) |> PDF.register_font(:body, @font)

    assert_raise ArgumentError, ~r/label/, fn ->
      PDF.select_field(doc, 20, 20, "s", ["a"], label: "")
    end

    pdf = doc |> PDF.select_field(20, 20, "s", ["Café", "Paris"]) |> PDF.render()
    assert pdf =~ "/ToUnicode"
    refute pdf =~ "Helvetica"
  end

  test "only the requested profile declares PDF/UA" do
    for opts <- [[], [tagged: true], [pdfa: :a2b, tagged: true]] do
      pdf = PDF.render(PDF.new(opts))
      assert pdf == PDF.render(PDF.new([pdfua: false] ++ opts))
      refute pdf =~ "pdfuaid"
    end

    for opts <- [
          [pdfua: true],
          [pdfua: :ua2],
          [pdfua: :ua1, lang: "en"],
          [pdfua: :ua1, title: "A"],
          [form_font: "body"],
          [form_font: :courier]
        ] do
      assert_raise ArgumentError, fn -> PDF.new(opts) end
    end

    for opts <- [[tagged: false], [pdfa: :a2b], [title: "  "], [author: "a\0b"]] do
      assert_raise ArgumentError, fn -> PDF.new(Keyword.merge(@opts, opts)) end
    end

    doc = PDF.new(@opts)
    assert_raise ArgumentError, ~r/label/, fn -> PDF.checkbox(doc, 1, 1, "x", label: " ") end
    assert_raise ArgumentError, ~r/unknown font/, fn -> PDF.text_field(doc, 1, 1, "x") end

    assert_raise ArgumentError, ~r/form_font/, fn ->
      PDF.new(Keyword.delete(@opts, :form_font)) |> PDF.text_field(1, 1, "x")
    end

    pdf = doc |> PDF.checkbox(40, 40, "Box") |> PDF.render()
    assert pdf =~ "/S /Form"
    refute pdf =~ "Helvetica"
  end

  test "ordinary tagging falls back to the field name for a blank tooltip" do
    blank = PDF.new(tagged: true) |> PDF.text_field(10, 10, "City", label: " ") |> PDF.render()
    default = PDF.new(tagged: true) |> PDF.text_field(10, 10, "City") |> PDF.render()
    assert blank == default
    assert blank =~ "/Alt <FEFF0043006900740079>"
    assert blank =~ "/TU <FEFF0043006900740079>"
  end

  test "tagged links keep one owner across pages and inside table cells" do
    build = fn opts ->
      PDF.new(opts)
      |> PDF.paragraph(["Start ", {"first\fsecond", link: {:page, 1}}, " end"])
      |> PDF.table([{"Links", 180}], [[[{"row", link: "https://example.com"}]]])
      |> PDF.note(90, 90, "Notice")
      |> PDF.text_field(40, 140, "Name")
      |> PDF.render()
    end

    plain = build.([])
    refute plain =~ "/StructParent"
    refute plain =~ "/OBJR"
    pdf = build.(tagged: true)
    assert pdf == build.(tagged: true)
    assert length(:binary.matches(pdf, "/S /Link ")) == 2
    assert length(:binary.matches(pdf, "/Type /OBJR ")) == 5
    assert length(:binary.matches(pdf, "/StructParent ")) == 5
    assert pdf =~ "/S /Annot "
    assert pdf =~ "/S /Form "
  end

  @tag :tmp_dir
  test "unembedded fonts fail safely after flushing a page", %{tmp_dir: dir} do
    path = Path.join(dir, "original.pdf")
    File.write!(path, "original")

    assert_raise ArgumentError, ~r/PDF\/UA requires embedded/, fn ->
      PDF.write_stream!(path, @opts, fn doc ->
        doc |> PDF.checkbox(48, 48, "Copy") |> PDF.add_page() |> PDF.paragraph("Standard")
      end)
    end

    assert File.read!(path) == "original"
    assert File.ls!(dir) == ["original.pdf"]
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers expose labels, reading order and editable values", %{tmp_dir: dir} do
    opts = [table_of_contents: [font: :body]] ++ @opts

    build = fn doc ->
      doc
      |> PDF.register_font(:body, @font)
      |> PDF.paragraph("Request", tag: :h1, font: :body, bookmark: true)
      |> PDF.paragraph(["See ", {"the booking form", link: "#booking"}, " now."], font: :body)
      |> PDF.note(90, 100, "Bring ID.", title: "Reminder")
      |> PDF.add_page()
      |> PDF.paragraph("Booking", font: :body, id: "booking", tag: :h2)
      |> PDF.keep_together(fn group ->
        PDF.flow_block(group, 90, fn page, x, y ->
          page
          |> PDF.text(x, y + 14, "Full name", font: :body)
          |> PDF.text_field(x, y + 20, "name", value: "André", label: "Full name")
          |> PDF.checkbox(x, y + 55, "copy", label: "Email a copy", checked: true)
          |> PDF.text(x + 24, y + 67, "Email a copy", font: :body)
        end)
      end)
      |> PDF.add_page()
      |> PDF.text_field(48, 48, "City")
      |> PDF.checkbox(48, 80, "post", label: "Send by post")
      |> PDF.text_field(48, 120, "access",
        label: "Access requests",
        multiline: true,
        value: "Quiet seat\r\nNear the door"
      )
      |> PDF.radio_group(48, 200, "visit", [{"AM", "Morning"}, {"PM", "Afternoon"}],
        label: "Visit time",
        value: "AM"
      )
      |> PDF.select_field(48, 260, "room", ["Main hall", "Café", "Quiet room"],
        label: "Reading room",
        value: "Café"
      )
    end

    buffered = Path.join(dir, "buffered.pdf")
    stream = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new([compress: false] ++ opts)))
    PDF.write_stream!(stream, opts, build)
    {:ok, chunks} = PDF.stream_to([], fn chunks, data -> {:ok, [data | chunks]} end, opts, build)
    assert IO.iodata_to_binary(Enum.reverse(chunks)) == File.read!(stream)

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_pdfua.py"), buffered, stream],
        stderr_to_stdout: true
      )

    assert status == 0, out
  end
end
