defmodule Scribex.VisualTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @moduletag :reader
  @moduletag :tmp_dir

  test "both writers match the reference report across a table break", %{tmp_dir: dir} do
    opts = [
      size: {360, 360},
      margin: 24,
      header: {28, &header/3},
      page_numbers: [font: :sans],
      theme: [styles: [caption: [font: :sans, size: 9, color: "#354F5A"]]]
    ]

    buffered = Path.join(dir, "buffered.pdf")
    stream = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, report(PDF.new(opts)))
    PDF.write_stream!(stream, opts, &report/1)

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_visual.py"), buffered, stream],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end

  defp header(page, x, y) do
    page
    |> PDF.circle(x + 5, y + 5, 5, fill: "#DE612E")
    |> PDF.text(x + 18, y + 9, "PRINT STUDIO   /   2026", style: :caption, character_spacing: 1)
    |> PDF.line(x, y + 16, x + PDF.content_width(page), y + 16, color: "#ADC6CA")
  end

  defp report(doc) do
    # Embed every glyph so the snapshots don't depend on system font substitution.
    font = File.read!(Path.expand("../examples/DejaVuSans-subset.ttf", __DIR__))
    months = ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)
    orders = [28, 36, 20, 40, 35, 44, 32, 29, 48, 41, 52, 38]
    data = Enum.zip(months, orders)

    doc
    |> PDF.register_font(:sans, font)
    |> PDF.paragraph("Monthly orders", font: :sans, size: 21, leading: 32, color: "#143D46")
    |> PDF.flow_block(110, fn page, x, y ->
      PDF.chart(page, x, y, :bar, data,
        width: PDF.content_width(page),
        height: 110,
        colors: ["#17796E"]
      )
    end)
    |> PDF.space(14)
    |> PDF.table(
      [{"Month", {:flex, 1}}, {"Orders", 90, :right}, {"Prints", 90, :right}],
      Stream.map(data, fn {month, count} -> [month, count, count * 25] end),
      font: :sans,
      size: 11,
      leading: 14,
      padding: 5,
      header_fill: "#143D46",
      striped: {"#FFFFFF", "#EFF7F6"},
      footer: ["Total", Enum.sum(orders), Enum.sum(orders) * 25],
      footer_fill: "#FADEC9"
    )
  end
end
