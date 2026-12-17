defmodule Scribex.TaggingTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @jpeg File.read!(Path.join(__DIR__, "fixtures/swatch.jpg"))
  @svg ~s(<svg viewBox="0 0 10 10"><circle cx="5" cy="5" r="4"/></svg>)

  test "tags are opt-in, deterministic and independent of measurement" do
    build = fn opts ->
      PDF.new(opts)
      |> PDF.paragraph("Title", tag: :h3)
      |> PDF.text(50, 180, "Draft", tag: :artifact)
      |> PDF.image(50, 80, @jpeg, 24, alt: "Red")
    end

    plain = PDF.render(build.([]))
    assert plain == PDF.render(build.(tagged: false))
    assert plain =~ "%PDF-1.4"

    for token <- ~w(/StructTreeRoot /StructParents /MarkInfo /Artifact /MCID /Alt),
        do: refute(plain =~ token)

    opts = [tagged: true, compress: false]
    doc = build.(opts)
    result = PDF.render(doc)
    assert result == PDF.render(build.(opts))
    assert result == IO.iodata_to_binary(PDF.to_iodata(doc))
    assert PDF.remaining_height(doc) == PDF.remaining_height(build.([]))
    assert PDF.measure_paragraph(doc, "Title", tag: :h3) == PDF.measure_paragraph(doc, "Title")
    assert result =~ "%PDF-1.5"
    assert result =~ "/H3 << /MCID 0 >> BDC"
    assert result =~ "/Figure << /MCID 1 >> BDC"
    assert result =~ "/Artifact BMC"
    refute result =~ "/MCID 2"
  end

  test "repeated labels in continuous columns are decorative on the same page" do
    pdf =
      PDF.new(size: {240, 100}, margin: 10, tagged: true, compress: false)
      |> PDF.columns(2, fn page ->
        PDF.table(page, [{"Key", 95}], [["A"], ["B"], ["C"], ["D"]],
          size: 10,
          leading: 12,
          padding: 3
        )
      end)
      |> PDF.render()

    assert length(:binary.matches(pdf, "/Type /Page ")) == 1
    assert length(:binary.matches(pdf, "<4B6579> Tj")) == 2
    assert length(:binary.matches(pdf, "/S /TH ")) == 1
    assert length(:binary.matches(pdf, "/S /TD ")) == 4
  end

  test "a page with only decorative content has an empty parent array" do
    pdf = PDF.new(tagged: true) |> PDF.image(20, 20, @jpeg, 25) |> PDF.render()
    assert pdf =~ "/StructParents 0"
    assert pdf =~ "/Nums [0 []"
    refute pdf =~ "/Figure"
  end

  test "each figure placement can carry an alternative, including a reused form" do
    pdf =
      PDF.new(tagged: true)
      |> PDF.register_component(:stamp, {30, 20}, &PDF.text(&1, 0, 12, "PAID"))
      |> PDF.component(10, 10, :stamp, alt: "Paid")
      |> PDF.component(50, 10, :stamp, alt: "")
      |> PDF.svg(10, 40, @svg, 20, alt: "Circle")
      |> PDF.code128(10, 90, "ABC", alt: "ABC")
      |> PDF.qr_code(10, 150, "123", alt: "123")
      |> PDF.chart(10, 250, :bar, [{"A", 2}], width: 260, height: 150, alt: "A has two")
      |> PDF.render()

    assert length(:binary.matches(pdf, "/S /Figure")) == 5
    assert length(:binary.matches(pdf, "/Alt <FEFF")) == 5
    refute pdf =~ "/S /P "
  end

  test "invalid tags, language and descriptions fail before encoding" do
    for opts <- [[tagged: :yes], [lang: ""], [lang: "en) /Bad ("], [lang: "en\n"], [lang: 12]] do
      assert_raise ArgumentError, fn -> PDF.new(opts) end
    end

    doc = PDF.new(tagged: true)
    assert_raise ArgumentError, fn -> PDF.text(doc, 0, 0, "title", tag: :h7) end
    assert_raise ArgumentError, fn -> PDF.paragraph(doc, "a", tag: "P") end
    assert_raise ArgumentError, fn -> PDF.measure_paragraph(doc, "a", tag: nil) end

    assert_raise ArgumentError, fn ->
      PDF.table(doc, [{"ID", 80}], [], heading: {"X", tag: :bad})
    end

    for invalid <- [[42], [alt: "one", alt: "two"]] do
      assert_raise ArgumentError, fn -> PDF.image(doc, 0, 0, @jpeg, 10, invalid) end
    end

    for alt <- [nil, false, "   ", "a\0b", <<255>>, String.duplicate("x", 8193)] do
      assert_raise ArgumentError, ~r/alt/, fn -> PDF.image(doc, 0, 0, <<>>, 10, alt: alt) end
    end
  end

  @tag :tmp_dir
  test "invalid descriptions after a flush preserve the destination", %{tmp_dir: dir} do
    path = Path.join(dir, "original.pdf")
    File.write!(path, "original")

    assert_raise ArgumentError, ~r/alt/, fn ->
      PDF.write_stream!(path, [tagged: true], fn doc ->
        doc |> PDF.paragraph("First") |> PDF.add_page() |> PDF.svg(0, 0, @svg, 20, alt: <<255>>)
      end)
    end

    assert File.read!(path) == "original"
    assert File.ls!(dir) == ["original.pdf"]
  end

  @tag :reader
  @tag :tmp_dir
  test "logical order, page parents and table spans agree in both writers", %{tmp_dir: dir} do
    opts = [
      size: {240, 160},
      margin: 20,
      page_numbers: true,
      table_of_contents: true,
      header: {14, fn page, x, y -> PDF.text(page, x, y + 10, "Report") end},
      lang: "en-GB"
    ]

    build = fn doc ->
      rows =
        [
          [{Enum.map_join(1..20, "\n", &"part#{&1}"), rowspan: 2}, "one"],
          ["two"],
          [{"both", colspan: 2}],
          ["", "last"]
        ]
        |> Stream.map(fn row ->
          send(self(), :row)
          row
        end)

      doc
      |> PDF.paragraph("Stock", style: :heading, bookmark: true)
      |> PDF.keep_together(fn group ->
        group
        |> PDF.paragraph(["First ", {"line", font: :helvetica_bold}])
        |> PDF.flow_block(20, fn page, x, y ->
          page
          |> PDF.image(x, y, @jpeg, 12, alt: "Échantillon (A) 🚀")
          |> PDF.image(x + 20, y, @jpeg, 12, alt: "")
          |> PDF.image(x + 40, y, @jpeg, 12, alt: "Second")
        end)
      end)
      |> PDF.add_page()
      |> PDF.columns([1, 1], [
        fn left -> left |> PDF.paragraph("Left\fcontinued") |> PDF.paragraph("end") end,
        fn right -> PDF.paragraph(right, "Right") end
      ])
      |> PDF.add_page(size: {240, 172})
      |> PDF.container([padding: 3, border: "#123456"], fn box ->
        PDF.table(box, [{"Item", 96}, {"Count", 96}], rows,
          heading: "Orders",
          size: 10,
          leading: 12,
          padding: 2,
          footer: ["Total", 2]
        )
      end)
      |> PDF.transform([translate: {1, 1}], &PDF.text(&1, 20, 140, "Done", tag: :h3))
    end

    paths =
      for mode <- [:reference, :buffered, :stream] do
        path = Path.join(dir, "#{mode}.pdf")
        opts = Keyword.put(opts, :tagged, mode != :reference)

        if mode == :stream,
          do: PDF.write_stream!(path, opts, build),
          else: PDF.write!(path, build.(PDF.new(opts)))

        for _ <- 1..4, do: assert_received(:row)
        refute_received :row
        path
      end

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_tagging.py") | paths],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end
end
