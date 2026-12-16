defmodule Scribex.InteractiveTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  test "interactive objects are optional, positioned, escaped and deterministic" do
    doc = PDF.new(compress: false, size: {320, 240}) |> PDF.space(12)
    plain = PDF.render(doc)
    refute plain =~ "/AcroForm"
    refute plain =~ "/Annots"
    refute plain =~ "/Names"

    note = PDF.note(doc, 20, 100, "Hello (🚀)")
    refute PDF.render(note) =~ "/AcroForm"

    drawn =
      note
      |> PDF.text_field(10, 20, "owner", value: "É (\\) €")
      |> PDF.checkbox(10, 60, "send")
      |> PDF.attach_file("data.csv", "test", mime_type: "text/csv")

    assert PDF.remaining_height(doc) == PDF.remaining_height(drawn)
    pdf = PDF.render(drawn)
    assert pdf == PDF.render(drawn)
    assert pdf =~ "/Rect [10 196 190 220]"
    assert pdf =~ "/V <FEFF00C900200028005C0029002020AC>"
    assert pdf =~ "<C920285C292080> Tj"
    assert pdf =~ "/V /Off /DV /Off /AS /Off"
    assert pdf =~ "/Subtype /text#2Fcsv"
    refute pdf =~ "/NeedAppearances"
  end

  test "validates fields, note data, coordinates, options and file metadata" do
    doc = PDF.new()

    for name <- [nil, "", " ", "a.b", <<255>>, "x\0", String.duplicate("x", 256)] do
      assert_raise ArgumentError, fn -> PDF.checkbox(doc, 1, 1, name) end
      assert_raise ArgumentError, fn -> PDF.text_field(doc, 1, 1, name) end
    end

    for opts <- [
          :bad,
          [value: 1],
          [value: "first\nsecond"],
          [value: "🚀"],
          [value: String.duplicate("a", 4097)],
          [height: 10],
          [width: nil],
          [size: -1],
          [size: 11, size: 12],
          [label: false],
          [other: true]
        ] do
      assert_raise ArgumentError, fn -> PDF.text_field(doc, 0, 0, "name", opts) end
    end

    for opts <- [[size: 0], [size: 1.0e300], [checked: 1], [unknown: true]] do
      assert_raise ArgumentError, fn -> PDF.checkbox(doc, 1, 1, "box", opts) end
    end

    for content <- [" ", <<255>>, nil, String.duplicate("a", 8193)] do
      assert_raise ArgumentError, fn -> PDF.note(doc, 0, 0, content) end
    end

    assert_raise ArgumentError, fn -> PDF.note(doc, :x, 0, "note") end
    assert_raise ArgumentError, fn -> PDF.note(doc, 0, 0, "note", title: <<255>>) end

    for file <- [nil, "", "..", "../x", "a\\b", "x:y", "a\0", <<255>>, String.duplicate("x", 256)] do
      assert_raise ArgumentError, fn -> PDF.attach_file(doc, file, "") end
    end

    for mime <- ["no-type", "text/plain /Foo", "a/#2F", nil] do
      assert_raise ArgumentError, fn -> PDF.attach_file(doc, "a", "", mime_type: mime) end
    end

    assert_raise ArgumentError, fn -> PDF.attach_file(doc, "a", :invalid) end
    doc = PDF.attach_file(doc, "a", "1")
    assert_raise ArgumentError, ~r/duplicate attachment/, fn -> PDF.attach_file(doc, "a", "") end

    assert_raise ArgumentError, ~r/32 MiB/, fn ->
      PDF.attach_file(doc, "b", :binary.copy("a", 32 * 1024 * 1024))
    end
  end

  test "rejects annotations in graphic scopes and repeated content" do
    draw = &PDF.note(&1, 1, 1, "note")
    doc = PDF.new()
    assert_raise ArgumentError, ~r/transform/, fn -> PDF.transform(doc, [], draw) end

    assert_raise ArgumentError, ~r/transform/, fn ->
      PDF.transform(doc, [], &PDF.keep_together(&1, draw))
    end

    assert_raise ArgumentError, ~r/attachments/, fn ->
      PDF.transform(doc, [], &PDF.attach_file(&1, "ignored.txt", "a"))
    end

    assert_raise ArgumentError, ~r/clip/, fn -> PDF.clip(doc, {:rect, 0, 0, 50, 50}, draw) end

    assert_raise ArgumentError, ~r/component/, fn ->
      PDF.register_component(doc, :badge, {30, 30}, draw)
    end

    assert_raise ArgumentError, ~r/annotations/, fn ->
      PDF.new(header: {20, fn page, x, y -> PDF.checkbox(page, x, y, "repeat") end})
      |> PDF.render()
    end
  end

  @tag :tmp_dir
  test "field names are global and a failed stream preserves its destination", %{tmp_dir: dir} do
    build = fn doc ->
      doc |> PDF.text_field(12, 12, "one") |> PDF.add_page() |> PDF.checkbox(20, 20, "one")
    end

    assert_raise ArgumentError, ~r/duplicate form field/, fn -> PDF.render(build.(PDF.new())) end
    path = Path.join(dir, "original.pdf")
    File.write!(path, "original")
    assert_raise ArgumentError, ~r/duplicate form field/, fn -> PDF.write_stream!(path, build) end
    assert File.read!(path) == "original"
    assert File.ls!(dir) == ["original.pdf"]
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers support editing, notes, attachments and navigation together", %{tmp_dir: dir} do
    build = fn doc ->
      doc
      |> PDF.bookmark("Order", id: "order")
      |> PDF.paragraph([{"Next", link: "#next"}])
      |> PDF.text_field(20, 50, "buyer", value: "André (A)", label: "Nom complet")
      |> PDF.checkbox(20, 90, "copy", checked: true, size: 20)
      |> PDF.note(230, 50, "Adresse\n東京", title: "Détail")
      |> PDF.attach_file("z.bin", <<0, 255, 40, 41, 10>>)
      |> PDF.space(180)
      |> PDF.keep_together(fn group ->
        group
        |> PDF.destination("next")
        |> PDF.space(12)
        |> PDF.flow_block(40, fn page, x, y -> PDF.checkbox(page, x, y, "gift", size: 20) end)
      end)
      |> PDF.add_page(size: {400, 180})
      |> PDF.text_field(20, 30, "city", width: 260, height: 28, size: 14)
      |> PDF.attach_file("a.txt", "Café", mime_type: "text/plain")
    end

    opts = [size: {320, 240}, margin: 20, table_of_contents: true]
    buffered = Path.join(dir, "buffered.pdf")
    stream = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new([compress: false] ++ opts)))
    PDF.write_stream!(stream, opts, build)

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_interactive.py"), buffered, stream],
        stderr_to_stdout: true
      )

    assert status == 0, out
  end
end
