defmodule Scribex.SVGTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @icon """
  <?xml version="1.0" encoding="UTF-8"?>
  <svg xmlns="http://www.w3.org/2000/svg" viewBox="10 20 80 40">
    <!-- A two-colour badge with a transparent cutout. -->
    <g transform="translate(10 20)" fill="currentColor">
      <path fill-rule="evenodd" d="M-5-5h45v50h-45z M10 10h20v20h-20z"/>
      <rect x="40" width="40" height="40" fill="#00F"/>
      <circle cx="60" cy="20" r="10" fill="white" fill-opacity=".5"/>
    </g>
  </svg>
  """

  defp svg(body), do: "<svg width='40px' height='20'>#{body}</svg>"

  @dashes """
  <svg viewBox="0 0 40 20" fill="none" stroke="black" stroke-width="2"
       stroke-dasharray="4 2" stroke-dashoffset="-2">
    <path d="M0 2H40"/>
    <line y1="6" x2="40" y2="6" stroke-dashoffset="2"/>
    <line y1="10" x2="40" y2="10" stroke-dasharray="none"/>
    <g stroke-dashoffset="0" stroke-dasharray="5 100">
      <rect x="2" y="13" width="12" height="5"/>
      <circle cx="21" cy="16" r="3"/>
      <line x1="28" y1="16" x2="40" y2="16" stroke-linecap="round" stroke-dasharray="0 4"/>
    </g>
  </svg>
  """

  test "positioned vector drawing supports theme colours, clipping and changing page sizes" do
    doc = PDF.new(compress: false, theme: [colors: [accent: "#FF0000"]]) |> PDF.space(12)
    placed = PDF.svg(doc, 20, 40, @icon, 160, color: :accent)
    assert PDF.remaining_height(doc) == PDF.remaining_height(placed)
    assert PDF.render(placed) == PDF.render(PDF.svg(doc, 20, 40, @icon, 160, color: "#FF0000"))

    pdf = placed |> PDF.add_page(size: {200, 200}) |> PDF.svg(10, 20, @icon, 80) |> PDF.render()
    refute pdf =~ "/Subtype /Image"
    assert pdf =~ "10 140.0 80 40.0 re W n"
    assert pdf =~ "f* Q"
    assert length(:binary.matches(pdf, "/Type /ExtGState")) == 1
  end

  test "shapes inherit stroke styles, accept local overrides and support nested transforms" do
    data =
      svg("""
      <g stroke="#abc" fill="none" stroke-width="2" stroke-linecap="round" stroke-linejoin="bevel">
        <line x2="40" y2="20"/>
        <polyline points="0,1 5,6 7,8" transform="scale(2 1)"/>
        <polygon points="0,1 5,6 7,8" fill="black" fill-rule="evenodd"/>
        <ellipse cx="9" cy="8" rx="3" ry="4" transform="rotate(30,9,8)"/>
        <rect rx="2" width="10" height="12" stroke="none" fill="#ffffff"/>
        <circle r="3" stroke-width="0"/>
      </g>
      """)

    pdf = PDF.new(compress: false) |> PDF.svg(0, 0, data, 80) |> PDF.render()
    assert length(:binary.matches(pdf, "1 J 2 j 4 M")) == 4
    assert pdf =~ "B* Q"
    assert pdf =~ "h f Q"
    assert pdf =~ "0.66667 0.73333 0.8 RG"
    assert length(:binary.matches(pdf, " cm ")) == 3
  end

  test "path data handles implicit segments, exponents, subpaths and reflected controls" do
    assert Scribex.SVG.Path.parse("m.5-2 1e1,2H1v5zm1,2") ==
             [
               {:move_to, 0.5, -2},
               {:line_to, 10.5, 0},
               {:line_to, 1, 0},
               {:line_to, 1, 5},
               :close,
               {:move_to, 1.5, 0}
             ]

    assert Scribex.SVG.Path.parse("M0 0q3 6 6 0t6 0 C13 0 14 2 15 0s2 0 3 0") ==
             [
               {:move_to, 0, 0},
               {:curve_to, 2, 4, 4, 4, 6, 0},
               {:curve_to, 8, -4, 10, -4, 12, 0},
               {:curve_to, 13, 0, 14, 2, 15, 0},
               {:curve_to, 16, -2, 17, 0, 18, 0}
             ]
  end

  test "dash lengths and offsets inherit independently and reset between shapes" do
    data = """
    <svg viewBox="0 0 40 20" stroke="black" stroke-dashoffset="-1">
      <g stroke-dasharray=" 3, 1 .5 " transform="scale(2)">
        <line x2="10"/>
        <line x2="10" stroke-dashoffset="1e1"/>
        <line x2="10" stroke-dasharray="none"/>
        <line x2="10" stroke-dasharray="0,0"/>
        <line x2="10" stroke-dasharray="2"/>
        <rect width="8" height="5" stroke="none"/>
        <circle r="4" stroke-width="0"/>
        <path d="M1 1L4 5"/>
      </g>
      <line x2="10"/>
    </svg>
    """

    pdf = PDF.new(compress: false) |> PDF.svg(0, 0, data, 100) |> PDF.render()
    pattern = "[3.0 1.0 0.5 3.0 1.0 0.5]"
    assert length(:binary.matches(pdf, pattern <> " 8.0 d ")) == 2
    assert pdf =~ pattern <> " 1.0 d "
    assert pdf =~ "[2.0 2.0] 3.0 d "
    assert length(:binary.matches(pdf, " d ")) == 4
  end

  test "dash lists require separators, bounded nonnegative lengths and a scalar offset" do
    draw = fn attr ->
      PDF.svg(PDF.new(), 0, 0, svg("<line stroke='black' x2='40' #{attr}/>"), 80)
    end

    for array <- [
          "",
          " ",
          ",1",
          "1,",
          "1,,2",
          "1, ,2",
          "1+2",
          "1.2.3",
          "-1 2",
          "1px 2",
          "5%",
          "1e-8",
          "1000001",
          "url(#id)",
          String.duplicate("1 ", 65)
        ] do
      assert_raise ArgumentError, ~r/SVG/, fn -> draw.("stroke-dasharray='#{array}'") end
    end

    for offset <- ["", "none", "1 2", "1px", "10%", "-1000001"] do
      assert_raise ArgumentError, ~r/SVG/, fn -> draw.("stroke-dashoffset='#{offset}'") end
    end

    assert draw.("stroke-dasharray='#{String.duplicate("1 ", 64)}'")
  end

  test "unsupported XML, elements, attributes and invalid geometry are rejected" do
    for data <- [
          "",
          <<255>>,
          "<svg/>",
          "<svg viewBox='0 0 0 2'/>",
          "<svg width='1' height='-1'/>",
          "<!DOCTYPE svg>" <> @icon,
          "<other/>",
          svg("<g></svg>"),
          svg("<g>text</g>"),
          svg("<g x='1' x='2'/>"),
          svg("<g id='&example;'/>"),
          svg("<g id='x'id='y'/>"),
          svg("<script/>"),
          svg("<image href='file.png'/>"),
          svg("<use href='#logo'/>"),
          svg("<g fill='url(#paint)'/>"),
          svg("<g style='fill:red'/>"),
          svg("<g stroke-opacity='1.1'/>"),
          svg("<g transform='scale(0)'/>"),
          svg("<circle r='-1'/>"),
          svg("<ellipse rx='1'/>"),
          svg("<line><g/></line>"),
          svg("<polygon points='0,1 2,3 4'/>"),
          svg("<polyline points='1,2'/>"),
          svg("<rect width='4' height='4' rx='4'/>"),
          svg("<rect width='3em' height='3'/>"),
          svg("<path/>"),
          @icon <> "<svg/>",
          "<!--" <> @icon
        ] do
      assert_raise ArgumentError, fn -> PDF.svg(PDF.new(), 0, 0, data, 50) end
    end

    for d <- [
          "",
          "L1 1",
          "M1",
          "M,0 1",
          "M1 1,",
          "M2 3L",
          "M1 1z3 4",
          "M1 2a2 2 0 0 1 4 5",
          "M1e999 2",
          "M0 0C0 0 0 0 1 2 3"
        ] do
      assert_raise ArgumentError, fn -> PDF.svg(PDF.new(), 0, 0, svg("<path d='#{d}'/>"), 10) end
    end
  end

  test "closed groups and viewBox dimensions at the supported limits" do
    nested = fn n -> svg(String.duplicate("<g>", n) <> String.duplicate("</g>", n)) end
    box = fn width -> "<svg viewBox='0 0 #{width} 1'/>" end

    for data <- [nested.(11), box.("0.00001"), box.("1000000")] do
      assert PDF.svg(PDF.new(), 0, 0, data, 10) |> PDF.render() =~ "%PDF"
    end

    for {data, reason} <- [
          {nested.(12), ~r/12 levels/},
          {box.("0.000009"), ~r/viewBox/},
          {box.("1000001"), ~r/SVG number/},
          {binary_part(@icon, 0, byte_size(@icon) - 2), ~r/SVG closing tag/}
        ] do
      assert_raise ArgumentError, reason, fn -> PDF.svg(PDF.new(), 0, 0, data, 10) end
    end
  end

  test "input bounds and invalid options raise ArgumentError" do
    for {data, reason} <- [
          {:binary.copy("x", 262_145), ~r/256 KiB/},
          {svg(String.duplicate("<g>", 12)), ~r/12 levels/},
          {svg(String.duplicate("<g/>", 1024)), ~r/1024 elements/},
          {svg("<path d='M" <> String.duplicate("1 2 ", 8192) <> "'/>"), ~r/tokens/}
        ] do
      assert_raise ArgumentError, reason, fn -> PDF.svg(PDF.new(), 0, 0, data, 50) end
    end

    for opts <- [
          :invalid,
          [color: :missing],
          [height: 0],
          [radius: -1],
          [align: :left],
          [foo: 1],
          [color: "#123456", color: "#fedcba"]
        ] do
      assert_raise ArgumentError, fn -> PDF.svg(PDF.new(), 0, 0, @icon, 40, opts) end
    end
  end

  @tag :tmp_dir
  test "invalid SVG after a flushed page preserves the streaming destination", %{tmp_dir: dir} do
    path = Path.join(dir, "original.pdf")
    File.write!(path, "original")

    assert_raise ArgumentError, ~r/unsupported SVG element/, fn ->
      PDF.write_stream!(path, fn doc ->
        doc |> PDF.svg(0, 0, @icon, 40) |> PDF.add_page() |> PDF.svg(0, 0, svg("<text/>"), 40)
      end)
    end

    assert File.read!(path) == "original"
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers render vector crops, curves, dashes, opacity and isolated clips", %{
    tmp_dir: dir
  } do
    opts = [size: {180, 120}, margin: 0]

    paint = fn doc ->
      doc
      |> PDF.svg(10, 10, @icon, 80, height: 60, color: "#FF0000")
      |> PDF.svg(110, 20, @icon, 40, height: 40, fit: :cover, align: :right, radius: 20)
      |> PDF.svg(10, 80, svg("<path d='M0 20 Q20 -16 40 20Z' fill='#0F0'/>"), 60)
      |> PDF.svg(76, 74, @dashes, 80)
      |> PDF.rect(160, 90, 10, 10, fill: "#000000")
    end

    build = fn doc -> doc |> paint.() |> PDF.add_page(size: {200, 140}) |> paint.() end
    buffered = Path.join(dir, "buffered.pdf")
    stream = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(stream, opts, build)
    {:ok, chunks} = PDF.stream_to([], fn chunks, data -> {:ok, [data | chunks]} end, opts, build)
    assert IO.iodata_to_binary(Enum.reverse(chunks)) == File.read!(stream)

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_svg.py"), buffered, stream],
        stderr_to_stdout: true
      )

    assert status == 0, out
  end
end
