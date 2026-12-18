defmodule Scribex.PDFATest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @font File.read!(Path.expand("../examples/DejaVuSans-subset.ttf", __DIR__))
  @png File.read!(Path.join(__DIR__, "fixtures/rgba-adam7.png"))

  test "archival output is opt-in and deterministic" do
    plain = PDF.render(PDF.new())
    assert plain == PDF.render(PDF.new(pdfa: false))
    refute plain =~ "/OutputIntents"
    refute plain =~ "/Metadata"
    refute plain =~ "/ID ["

    doc = PDF.new(pdfa: :a2b, title: "A & <B>\rC", author: "Zoë")
    pdf = PDF.render(doc)
    assert pdf == IO.iodata_to_binary(PDF.to_iodata(doc))
    assert pdf =~ "%PDF-1.7"
    assert pdf =~ "A &amp; &lt;B&gt;&#13;C"
    assert pdf =~ "<rdf:li>Zoë</rdf:li>"
    assert pdf =~ "/S /GTS_PDFA1"
    assert pdf =~ ~r|/ID \[<([0-9A-F]{32})> <\1>\]|
  end

  test "invalid profiles, metadata and page boxes are rejected" do
    for value <- [true, nil, :a1b, "2b"] do
      assert_raise ArgumentError, ~r/pdfa/, fn -> PDF.new(pdfa: value) end
    end

    for value <- ["\0", "\u000B", "\uFFFF", String.duplicate("x", 16_383)] do
      assert_raise ArgumentError, ~r/title/, fn -> PDF.new(pdfa: :a2b, title: value) end
      assert_raise ArgumentError, ~r/author/, fn -> PDF.new(pdfa: :a2b, author: value) end
    end

    # Validate the PDF encoding, even when the UTF-8 input is longer.
    assert PDF.new(pdfa: :a2b, title: String.duplicate("書", 16_382)) |> PDF.render() =~
             "/Metadata"

    opts = [pdfa: :a2b, margin: 0]
    doc = PDF.new([size: {3, 14_400}] ++ opts)
    assert_raise ArgumentError, ~r/dimensions/, fn -> PDF.new([size: {2, 20}] ++ opts) end
    assert_raise ArgumentError, ~r/dimensions/, fn -> PDF.add_page(doc, size: {20, 14_401}) end
  end

  test "unsupported interactive objects and oversized navigation strings fail" do
    doc = PDF.new(pdfa: :a2b)
    assert_raise ArgumentError, ~r/PDF\/A/, fn -> PDF.text_field(doc, 20, 20, "name") end
    assert_raise ArgumentError, ~r/PDF\/A/, fn -> PDF.checkbox(doc, 20, 20, "ok") end
    assert_raise ArgumentError, ~r/PDF\/A/, fn -> PDF.note(doc, 20, 20, "note") end
    assert_raise ArgumentError, ~r/PDF\/A/, fn -> PDF.attach_file(doc, "a.txt", "a") end
    long = String.duplicate("x", 16_383)
    assert_raise ArgumentError, ~r/bookmark/, fn -> PDF.bookmark(doc, long) end
    assert_raise ArgumentError, ~r/destination/, fn -> PDF.destination(doc, long) end

    assert_raise ArgumentError, ~r/URI/, fn ->
      PDF.paragraph(doc, [{"go", link: "https://example.com/" <> long <> long}])
    end
  end

  defp nested(doc, 0), do: PDF.line(doc, 1, 1, 20, 20)
  defp nested(doc, n), do: PDF.transform(doc, [], &nested(&1, n - 1))

  test "graphics stack and text string limits include drawing operations" do
    doc = PDF.new(pdfa: :a2b, tagged: true) |> PDF.register_font(:body, @font)
    assert nested(doc, 27) |> PDF.render() =~ "%PDF-1.7"

    assert_raise ArgumentError, ~r/nesting/, fn -> nested(doc, 28) |> PDF.render() end

    assert_raise ArgumentError, ~r/text run/, fn ->
      PDF.text(doc, 0, 10, String.duplicate("a", 16_384), font: :body, size: 0.04)
    end
  end

  @tag :tmp_dir
  test "all used fonts must be embedded, even after streaming a complete page", %{tmp_dir: dir} do
    path = Path.join(dir, "record.pdf")
    File.write!(path, "original")
    header = {20, fn doc, x, y -> PDF.text(doc, x, y + 12, "Draft") end}

    for opts <- [[], [page_numbers: true], [header: header]] do
      build = fn doc ->
        doc =
          doc
          |> PDF.register_font(:body, @font)
          |> PDF.paragraph("A", font: :body)
          |> PDF.add_page()

        if opts == [], do: PDF.paragraph(doc, "B"), else: doc
      end

      options = [pdfa: :a2b] ++ opts

      assert_raise ArgumentError, ~r/embedded fonts.*helvetica/, fn ->
        PDF.render(build.(PDF.new(options)))
      end

      assert_raise ArgumentError, ~r/embedded fonts.*helvetica/, fn ->
        PDF.write_stream!(path, options, build)
      end

      assert File.read!(path) == "original"
      assert File.ls!(dir) == ["record.pdf"]
    end
  end

  @tag :tmp_dir
  test "stream identifiers include flushed content even if the resources match", %{tmp_dir: dir} do
    ids =
      for x <- [1, 2, 1] do
        path = Path.join(dir, "record.pdf")

        PDF.write_stream!(path, [pdfa: :a2b], fn doc ->
          doc |> PDF.line(x, 20, 50, 20) |> PDF.add_page()
        end)

        [_, id] = Regex.run(~r|/ID \[<([0-9A-F]{32})>|, File.read!(path))
        id
      end

    assert [a, b, a] = ids
    refute a == b
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers embed resources, preserve metadata and render the same pages", %{
    tmp_dir: dir
  } do
    opts = [
      pdfa: :a2b,
      title: "Étude & <records> 🚀",
      author: "A & B",
      page_numbers: [font: :body],
      table_of_contents: [font: :body],
      header: {22, fn page, x, y -> PDF.text(page, x, y + 12, "Archive", font: :body) end}
    ]

    paths =
      for subset <- [false, true], writer <- [:buffered, :stream] do
        path = Path.join(dir, "#{writer}-#{subset}.pdf")
        options = [compress: subset, tagged: subset] ++ opts

        build = fn doc ->
          doc
          |> PDF.register_font(:body, @font, subset: subset)
          |> PDF.paragraph("Record", font: :body, bookmark: true)
          |> PDF.rect(48, 110, 150, 100, fill: "#8822EE", opacity: 0.6)
          |> PDF.image(60, 120, @png, 80, alt: "Swatch")
          |> PDF.add_page(size: :letter)
          |> PDF.paragraph([{"Reference", link: "https://example.com"}], font: :body)
        end

        case writer do
          :buffered -> PDF.write!(path, build.(PDF.new(options)))
          :stream -> PDF.write_stream!(path, options, build)
        end

        path
      end

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_pdfa.py") | paths], stderr_to_stdout: true)

    assert status == 0, out
  end
end
