defmodule Scribex.HyphenationTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @style [font: :courier, size: 10, leading: 12, hyphenation: "en-US"]
  @font File.read!(Path.expand("../examples/DejaVuSans-subset.ttf", __DIR__))

  defp lines(text, width, opts \\ []) do
    doc = PDF.new(compress: false)
    style = Keyword.merge(@style, Keyword.put(opts, :width, width))
    pdf = doc |> PDF.paragraph(text, style) |> PDF.render()
    for [_, hex] <- Regex.scan(~r/<([A-F0-9]+)> Tj/, pdf), do: Base.decode16!(hex)
  end

  test "patterns, exceptions and punctuation preserve original spelling" do
    assert lines("Hyphenation", 42) == ["Hyphen-", "ation"]
    assert lines("internationalization", 42) == ["inter-", "nation-", "aliza-", "tion"]
    assert lines("(associate)", 36) == ["(asso-", "ciate)"]
    assert lines("projects", 36) == ["projec", "ts"]
    assert lines("present", 30) == ["prese", "nt"]
    assert lines("An extraordinary", 54, hyphenation: "EN-us") == ["An extra-", "ordinary"]
  end

  test "no inserted characters without a chosen break, even with kerning and tracking" do
    opts = [font: :times, kerning: true, character_spacing: 0.3, width: 200]

    render = fn options ->
      PDF.new() |> PDF.paragraph("An extraordinary project", options) |> PDF.render()
    end

    assert render.(opts) == render.([{:hyphenation, "en"} | opts])
    assert render.(opts) == render.([{:hyphenation, false} | opts])
    assert lines("hyphenation", 42, hyphenation: false) == ["hyphena", "tion"]
    assert lines("hyphenation", 12) == ["hy", "ph", "en", "at", "io", "n"]
  end

  test "mixed tokens, non-ASCII words and large identifiers keep existing wrap rules" do
    for word <- [
          "hyphenation42",
          "hyphenation.net",
          "hyphenation_name",
          "hyphenationé",
          "hyphenation\u00A0test",
          String.duplicate("hyphenation", 6)
        ] do
      assert lines(word, 42) == lines(word, 42, hyphenation: false)
    end
  end

  test "spacing, links and span boundaries participate in the same break calculation" do
    spans = ["An ex", {"tra", font: :courier_bold}, "ordinary"]
    doc = PDF.new()

    for text <- [spans, "An extraordinary"], direction <- [:logical, :ltr, :auto, :rtl] do
      opts = @style ++ [direction: direction, width: 62, character_spacing: 1]
      assert PDF.measure_paragraph(doc, text, opts) == %{line_count: 2, height: 24}
      assert PDF.measure_paragraph(doc, text, Keyword.put(opts, :width, 61.99)).line_count == 3
      page = PDF.paragraph(doc, text, opts)
      assert_in_delta PDF.remaining_height(doc) - PDF.remaining_height(page), 24, 0.0001
    end

    assert lines(spans, 54) == ["An ex", "tra-", "ordinary"]
  end

  test "a theme applies to the whole paragraph and an explicit false overrides it" do
    doc = PDF.new(theme: [styles: [prose: @style, narrow: [extends: :prose]]])
    opts = [style: :narrow, width: 54]
    assert PDF.measure_paragraph(doc, "An extraordinary", opts).height == 24

    assert PDF.measure_paragraph(doc, "An extraordinary", [{:hyphenation, false} | opts]).height ==
             36

    assert PDF.measure_paragraph(doc, "An extraordinary\n\fhyphenation", opts).height == 60
  end

  test "reject unknown languages in themes, paragraphs and cells" do
    for bad <- [true, :english, nil, "fr", "en-GB", "en_US", <<255, 0>>] do
      assert_raise ArgumentError, ~r/hyphenation/, fn ->
        PDF.measure_paragraph(PDF.new(), "text", hyphenation: bad)
      end
    end

    assert_raise ArgumentError, ~r/hyphenation/, fn ->
      PDF.new(theme: [styles: [body: [hyphenation: 1]]])
    end

    assert_raise ArgumentError, ~r/hyphenation/, fn ->
      PDF.table(PDF.new(), [{"Key", 90}], [[{"value", hyphenation: :bad}]])
    end
  end

  @tag :tmp_dir
  test "failed hyphenation after a flushed page preserves the original destination", %{
    tmp_dir: dir
  } do
    path = Path.join(dir, "text.pdf")
    File.write!(path, "original")

    assert_raise ArgumentError, ~r/hyphenation/, fn ->
      PDF.write_stream!(path, fn doc ->
        doc
        |> PDF.paragraph("hyphenation", [{:width, 42} | @style])
        |> PDF.add_page()
        |> PDF.paragraph("paragraph", hyphenation: "unsupported")
      end)
    end

    assert File.read!(path) == "original"
    assert File.ls!(dir) == ["text.pdf"]
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers preserve column breaks, cell overrides, Unicode and link bounds", %{
    tmp_dir: dir
  } do
    opts = [size: {110, 44}, margin: 10, tagged: true]

    build = fn doc ->
      doc
      |> PDF.columns(2, [gap: 6], fn column ->
        text = "hyphenation\nhyphenation\nhyphenation"
        assert PDF.measure_paragraph(column, text, @style) == %{line_count: 6, height: 72}
        PDF.paragraph(column, text, @style)
      end)
      |> PDF.add_page(size: {140, 94})
      |> PDF.table(
        [{"With", 46}, {"Off", 46}],
        [["hyphenation", {"hyphenation", hyphenation: false}]],
        [padding: 2] ++ @style
      )
      |> PDF.add_page(size: {200, 90})
      |> PDF.register_font(:deja, @font)
      |> PDF.paragraph(
        "hyphenation",
        Keyword.merge(@style, width: 42, font: :deja, direction: :auto)
      )
      |> PDF.paragraph([{"hyphenation", link: "https://example.org/"}], [width: 42] ++ @style)
    end

    buffered = Path.join(dir, "buffered.pdf")
    stream = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(stream, opts, build)
    {:ok, chunks} = PDF.stream_to([], fn chunks, data -> {:ok, [data | chunks]} end, opts, build)
    assert IO.iodata_to_binary(Enum.reverse(chunks)) == File.read!(stream)

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_hyphenation.py"), buffered, stream],
        stderr_to_stdout: true
      )

    assert status == 0, out
  end
end
