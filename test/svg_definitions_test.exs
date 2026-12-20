defmodule Scribex.SVGDefinitionsTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @stops "<stop offset='0' stop-color='black'/><stop offset='100%' stop-color='white'/>"
  @art """
  <svg viewBox="0 0 240 160">
    <g transform="translate(10 10)" clip-path="url(#porthole)" fill="url(#sky)">
      <rect width="100" height="60"/>
    </g>
    <rect x="130" y="10" width="100" height="60" fill="url(#sun)" clip-path="url(#oval)"/>
    <path d="M10 90h100v60h-100z M50 110h20v20h-20z" fill-rule="evenodd"
          fill="url(#bands)" stroke="black" stroke-width="4" stroke-dasharray="8 4"/>
    <g clip-path="url(#frame)">
      <rect x="120" y="80" width="120" height="80" fill="url(#absolute)" fill-opacity=".5"/>
    </g>
    <rect x="116" y="76" width="8" height="8" fill="black"/>
    <defs>
      <clipPath id="porthole" transform="translate(50 30)"><circle r="28"/></clipPath>
      <clipPath id="oval" clipPathUnits="objectBoundingBox">
        <ellipse cx=".5" cy=".5" rx=".5" ry=".5"/>
      </clipPath>
      <clipPath id="frame">
        <path clip-rule="evenodd" transform="translate(130 90)" d="M0 0H100V60H0Z M40 20H60V40H40Z"/>
      </clipPath>
      <linearGradient id="sky">
        <stop offset="0" stop-color="#f00"/>
        <stop offset="25%" stop-color="currentColor"/>
        <stop offset="1" stop-color="#00f"/>
      </linearGradient>
      <radialGradient id="sun">#{@stops}</radialGradient>
      <linearGradient id="bands" gradientTransform="rotate(90 .5 .5)">
        <stop offset="50%" stop-color="#f00"/>
        <stop offset=".5" stop-color="#00f"/>
      </linearGradient>
      <linearGradient id="absolute" gradientUnits="userSpaceOnUse" x1="130" x2="230" href="#base"/>
      <linearGradient id="base">#{@stops}</linearGradient>
    </defs>
  </svg>
  """

  defp svg(defs, body), do: "<svg width='100' height='80'><defs>#{defs}</defs>#{body}</svg>"

  defp render(data) do
    PDF.new(size: {100, 80}, margin: 0, compress: false)
    |> PDF.svg(0, 0, data, 100)
    |> PDF.render()
  end

  test "gradients follow actual curve extrema and their opacity leaves the outline intact" do
    stops =
      "<stop offset='.2' stop-opacity='50%'/><stop offset='.6' stop-opacity='.5' stop-color='white'/>"

    gradient = "<linearGradient id='g'>#{stops}</linearGradient>"

    path =
      "<path d='M10 70C10 -10 90 -10 90 70Z' fill='url(#g)' fill-opacity='.5' stroke='black'/>"

    pdf = render(svg(gradient, path))
    assert pdf =~ "80.0 0 0 -60.0 10.0 70.0 cm /Sh1 sh Q"
    assert pdf =~ "/ca 0.25 /CA 1.0"
    assert pdf =~ "/Bounds [0.2 0.6]"
    assert pdf =~ "h S Q"
  end

  test "root clips combine primitives, and user-space percentages use viewport dimensions" do
    pdf =
      render("""
      <svg viewBox="0 0 100 80" clip-path="url(#two)">
        <defs>
          <clipPath id="two"><rect width="20" height="20"/><circle cx="20" cy="20" r="15"/></clipPath>
          <radialGradient id="spot" gradientUnits="userSpaceOnUse" cx="30%" cy="25%" fx="25%" r="12">
            #{@stops}
          </radialGradient>
        </defs>
        <rect width="100" height="80" fill="url(#spot)"/>
      </svg>
      """)

    assert pdf =~ "/Coords [25.0 20.0 0 30.0 20.0 12.0]"
    assert length(:binary.matches(pdf, "W n ")) == 3
  end

  test "local definitions are scoped to one placement and never painted on their own" do
    defs = "<linearGradient id='g'>#{@stops}</linearGradient>"
    data = svg(defs, "")
    refute render(data) =~ "/ShadingType"
    doc = PDF.new() |> PDF.svg(0, 0, data, 100)

    assert_raise ArgumentError, ~r/local SVG/, fn ->
      PDF.svg(doc, 0, 0, svg("", "<g fill='url(#g)'/>"), 100)
    end
  end

  test "external, malformed, missing, recursive and mismatched references are rejected" do
    gradient = "<linearGradient id='g'>#{@stops}</linearGradient>"
    clip = "<clipPath id='c'><circle r='2'/></clipPath>"

    for {defs, body} <- [
          {gradient, "<g fill='url(https://example.org/a.svg#g)'/>"},
          {gradient, "<g clip-path='url(#g)'/>"},
          {clip, "<g fill='url(#c)'/>"},
          {clip, "<g clip-path='url(file:///a.svg#c)'/>"},
          {clip, "<g clip-path='url(#missing)'/>"},
          {clip, "<g id='c'/>"},
          {clip <> clip, ""},
          {"<clipPath><rect width='2' height='2'/></clipPath>", ""},
          {"<clipPath id='c'><circle r='1' clip-path='url(#c)'/></clipPath>", ""},
          {"<clipPath id='c'><use href='#c'/></clipPath>", ""},
          {"<linearGradient id='g' href='https://example.org/#g'/>", ""},
          {"<linearGradient id='a' href='#b'/><linearGradient id='b' href='#a'/>", ""},
          {clip, "<g stroke='url(#c)'/>"},
          {gradient, "<g stroke='url(#missing)'/>"},
          {gradient, "<g stroke='url(https://example.org/a.svg#g)'/>"},
          {"<linearGradient id='g' x2='0'>#{@stops}</linearGradient>", ""},
          {"<linearGradient id='g' x2='1e-8'>#{@stops}</linearGradient>", ""},
          {"<linearGradient id='g' spreadMethod='repeat'>#{@stops}</linearGradient>", ""},
          {"<radialGradient id='g' r='0'>#{@stops}</radialGradient>", ""},
          {"<radialGradient id='g' fx='2'>#{@stops}</radialGradient>", ""},
          {"<linearGradient id='g'><stop offset='.7'/><stop offset='.5'/></linearGradient>", ""},
          {"<linearGradient id='g'><stop offset='101%'/><stop/></linearGradient>", ""},
          {"<linearGradient id='g'><stop stop-opacity='101%'/><stop/></linearGradient>", ""},
          {"<linearGradient id='g'>#{String.duplicate("<stop/>", 65)}</linearGradient>", ""},
          {"<script id='s'/>", ""}
        ] do
      assert_raise ArgumentError, fn -> render(svg(defs, body)) end
    end
  end

  test "reference budgets limit expansion, even for small input files" do
    defs = for i <- 1..129, into: "", do: "<clipPath id='c#{i}'><circle r='2'/></clipPath>"
    assert_raise ArgumentError, ~r/128 definitions/, fn -> render(svg(defs, "")) end

    path = "M0 0" <> String.duplicate("h1v1", 512)
    clip = "<clipPath id='c'><path d='#{path}'/></clipPath>"
    uses = String.duplicate("<g clip-path='url(#c)'/>", 64)
    assert_raise ArgumentError, ~r/expanded clip/, fn -> render(svg(clip, uses)) end

    chain = for n <- 1..8, into: "", do: "<linearGradient id='g#{n}' href='#g#{n + 1}'/>"
    base = "<linearGradient id='g9'>#{@stops}</linearGradient>"
    assert_raise ArgumentError, ~r/chain/, fn -> render(svg(chain <> base, "")) end
  end

  @tag :tmp_dir
  test "a bad reference after a flushed page preserves the original file", %{tmp_dir: dir} do
    path = Path.join(dir, "pass.pdf")
    File.write!(path, "original")

    assert_raise ArgumentError, ~r/local SVG/, fn ->
      PDF.write_stream!(path, fn doc ->
        doc
        |> PDF.svg(0, 0, @art, 240)
        |> PDF.add_page()
        |> PDF.svg(0, 0, svg("", "<g clip-path='url(#frame)'/>"), 10)
      end)
    end

    assert File.read!(path) == "original"
    assert File.ls!(dir) == ["pass.pdf"]
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers render clipped and transformed vector fills across page sizes", %{
    tmp_dir: dir
  } do
    opts = [size: {240, 160}, margin: 0, tagged: true]
    paint = fn doc -> PDF.svg(doc, 0, 0, @art, 240, color: "#00ff00", alt: "Samples") end
    build = fn doc -> doc |> paint.() |> PDF.add_page(size: {260, 180}) |> paint.() end
    buffered = Path.join(dir, "buffered.pdf")
    stream = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(stream, opts, build)
    {:ok, chunks} = PDF.stream_to([], fn chunks, data -> {:ok, [data | chunks]} end, opts, build)
    assert IO.iodata_to_binary(Enum.reverse(chunks)) == File.read!(stream)

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_svg_definitions.py"), buffered, stream],
        stderr_to_stdout: true
      )

    assert status == 0, out
  end
end
