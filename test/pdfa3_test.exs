defmodule Scribex.PDFA3Test do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @font File.read!(Path.expand("../examples/DejaVuSans-subset.ttf", __DIR__))
  @xml [mime_type: "text/xml", relationship: :data, factur_x: :minimum]

  test "PDF/A-3b keeps the archival restrictions and ordinary attachments stay unchanged" do
    doc = PDF.new(pdfa: :a3b)
    pdf = PDF.render(doc)
    assert pdf =~ "<pdfaid:part>3</pdfaid:part>"
    refute pdf =~ "/AF ["
    refute pdf =~ "xmlns:fx="

    assert_raise ArgumentError, ~r/embedded fonts/, fn ->
      PDF.paragraph(doc, "X") |> PDF.render()
    end

    assert_raise ArgumentError, ~r/PDF\/A/, fn -> PDF.checkbox(doc, 1, 1, "X") end
    assert_raise ArgumentError, ~r/PDF\/A/, fn -> PDF.note(doc, 1, 1, "X") end

    assert_raise ArgumentError, ~r/dimensions/, fn ->
      PDF.add_page(doc, size: {2, 20}, margin: 0)
    end

    assert_raise ArgumentError, ~r/cannot combine/, fn -> PDF.new(pdfa: :a3b, pdfua: :ua1) end

    assert_raise ArgumentError, ~r/PDF\/A-2b/, fn ->
      PDF.attach_file(PDF.new(pdfa: :a2b), "factur-x.xml", "<xml/>", @xml)
    end

    assert_raise ArgumentError, fn ->
      PDF.attach_file(PDF.new(), "factur-x.xml", "<xml/>", @xml)
    end

    ordinary = PDF.new() |> PDF.attach_file("factur-x.xml", "raw") |> PDF.render()
    assert ordinary =~ "application#2Foctet-stream"
    refute ordinary =~ "/AFRelationship"
  end

  test "document associations require explicit MIME types and known relationships" do
    doc = PDF.new(pdfa: :a3b)

    for opts <- [
          [relationship: :source],
          [mime_type: "text/plain"],
          [mime_type: "bad/mime /Key", relationship: :data],
          [mime_type: "text/plain", relationship: "Data"],
          [mime_type: "text/plain", relationship: :unknown],
          [mime_type: "text/plain", relationship: :data, modified_at: "today"]
        ] do
      assert_raise ArgumentError, fn -> PDF.attach_file(doc, "a.txt", "a", opts) end
    end

    for type <- [:source, :data, :alternative, :supplement, :unspecified] do
      attached =
        PDF.attach_file(doc, "factur-x.xml", "x", mime_type: "text/xml", relationship: type)

      pdf = PDF.render(attached)
      assert pdf =~ "/AFRelationship /#{String.capitalize(Atom.to_string(type))}"
      refute pdf =~ "xmlns:fx="
      assert pdf == PDF.render(attached)
    end
  end

  test "MINIMUM requires the matching file specification" do
    doc = PDF.new(pdfa: :a3b)

    for {name, bytes, changes} <- [
          {"invoice.xml", "x", []},
          {"factur-x.xml", "", []},
          {"factur-x.xml", "x", [mime_type: "application/xml"]},
          {"factur-x.xml", "x", [relationship: :alternative]},
          {"factur-x.xml", "x", [factur_x: :basic]}
        ] do
      assert_raise ArgumentError, ~r/factur_x/, fn ->
        PDF.attach_file(doc, name, bytes, Keyword.merge(@xml, changes))
      end
    end
  end

  @tag :reader
  @tag :tmp_dir
  test "associated files survive page flushes and both invoice writers preserve the XML", %{
    tmp_dir: dir
  } do
    opts = [pdfa: :a3b, tagged: true, lang: "en", page_numbers: [font: :body]]

    build = fn doc ->
      doc
      |> PDF.register_font(:body, @font)
      |> PDF.attach_file("z.bin", <<0, 255, 40, 41>>,
        mime_type: "application/octet-stream",
        relationship: :source
      )
      |> PDF.paragraph([{"See details", link: "#details"}], font: :body)
      |> PDF.add_page()
      |> PDF.paragraph("Details", id: "details", font: :body)
      |> PDF.attach_file("a.txt", "Café", mime_type: "text/plain", relationship: :supplement)
    end

    PDF.write!(Path.join(dir, "buffered.pdf"), build.(PDF.new(opts)))
    PDF.write_stream!(Path.join(dir, "stream.pdf"), opts, build)
    {:ok, chunks} = PDF.stream_to([], fn chunks, data -> {:ok, [data | chunks]} end, opts, build)
    assert IO.iodata_to_binary(Enum.reverse(chunks)) == File.read!(Path.join(dir, "stream.pdf"))

    for mode <- ["buffered", "stream"] do
      path = Path.join(dir, "invoice-#{mode}.pdf")

      args = [
        "-pa",
        Application.app_dir(:scribex, "ebin"),
        "examples/factur_x.exs",
        path,
        "examples/factur-x.xml",
        mode
      ]

      {out, status} = System.cmd("elixir", args, stderr_to_stdout: true)
      assert status == 0, out
    end

    {out, status} = System.cmd("python3", ["test/read_pdfa3.py", dir], stderr_to_stdout: true)
    assert status == 0, out
  end
end
