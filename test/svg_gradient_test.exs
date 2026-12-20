defmodule Scribex.SVGGradientTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @art """
  <svg viewBox="0 0 240 180">
    <defs>
      <linearGradient id="fade">
        <stop offset="0" stop-color="#f00" stop-opacity="0"/>
        <stop offset="1" stop-color="#f00" stop-opacity="1"/>
      </linearGradient>
      <linearGradient id="ink" gradientUnits="userSpaceOnUse" x1="10" x2="110">
        <stop offset="0" stop-color="#f00"/>
        <stop offset="1" stop-color="#00f"/>
      </linearGradient>
      <linearGradient id="line" gradientUnits="userSpaceOnUse" x1="10" x2="110" href="#fade"/>
      <radialGradient id="sun">
        <stop offset="0" stop-color="#0f0"/>
        <stop offset="1" stop-opacity="0" stop-color="#0f0"/>
      </radialGradient>
      <radialGradient id="ring" gradientUnits="userSpaceOnUse" gradientTransform="translate(180 155)"
                      cx="0" cy="0" r="50">
        <stop offset=".2" stop-color="#f00" stop-opacity="0"/>
        <stop offset=".6" stop-color="#f00" stop-opacity="100%"/>
        <stop offset=".6" stop-color="#0f0" stop-opacity=".5"/>
      </radialGradient>
      <clipPath id="window"><rect x="140" y="145" width="80" height="20"/></clipPath>
    </defs>
    <rect width="240" height="180" fill="#00f"/>
    <rect x="10" y="10" width="100" height="40" fill="url(#fade)" stroke="white" stroke-width="4"/>
    <rect x="130" y="10" width="100" height="40" fill="url(#sun)" stroke="url(#fade)" stroke-width="6"/>
    <line x1="10" x2="110" y1="70" y2="70" stroke="url(#ink)" stroke-width="10"/>
    <g transform="translate(120 0)">
      <line x1="10" x2="110" y1="70" y2="70" stroke="url(#line)" stroke-width="10"/>
    </g>
    <path d="M10 100 H110" fill="none" stroke="url(#line)" stroke-width="10" stroke-opacity=".5" stroke-dasharray="14 6"/>
    <rect x="130" y="90" width="100" height="40" fill="#fff" stroke="url(#fade)" stroke-width="10"/>
    <g transform="translate(10 120)">
      <rect width="100" height="40" fill="url(#fade)" fill-opacity=".5"/>
    </g>
    <g stroke="url(#ring)" clip-path="url(#window)">
      <line x1="130" x2="230" y1="155" y2="155" stroke-width="12"/>
    </g>
    <rect x="175" y="165" width="10" height="10" fill="white"/>
  </svg>
  """

  defp render(body) do
    svg = """
    <svg viewBox="0 0 100 80">
      <defs>
        <linearGradient id="g">
          <stop offset="0" stop-opacity=".5"/>
          <stop offset="1" stop-opacity="50%" stop-color="white"/>
        </linearGradient>
      </defs>
      #{body}
    </svg>
    """

    PDF.new(compress: false) |> PDF.svg(0, 0, svg, 100) |> PDF.render()
  end

  test "constant stop opacity multiplies stroke opacity without a mask" do
    pdf =
      render("""
      <g stroke="url(#g)" stroke-opacity=".5" stroke-dasharray="4 2" stroke-linecap="round">
        <path d="M5 5L65 5L5 65" fill="url(#g)" fill-opacity=".4" stroke-linejoin="bevel"/>
      </g>
      """)

    assert pdf =~ "/ca 0.2 /CA 0.25"
    assert pdf =~ "/Pattern CS /Ink SCN"
    assert pdf =~ "1 J 2 j 4 M"
    assert pdf =~ "/PatternType 2"
    assert length(:binary.matches(pdf, "/ShadingType")) == 1
    refute pdf =~ "/SMask"
  end

  test "empty object bounds and zero stroke widths skip gradient outlines" do
    pdf =
      render("""
      <line x2="80" stroke="url(#g)"/>
      <rect width="20" height="20" stroke-width="0" stroke="url(#g)"/>
      """)

    refute pdf =~ "/Pattern"
    refute pdf =~ "/ShadingType"
  end

  test "a singular stroke pattern is rejected at PDF precision" do
    assert_raise ArgumentError, ~r/PDF precision/, fn ->
      render("""
      <defs><linearGradient id="tiny" href="#g" gradientTransform="scale(.00001)"/></defs>
      <rect width=".01" height="1" stroke="url(#tiny)"/>
      """)
    end
  end

  @tag :tmp_dir
  test "an invalid stop after a flushed page preserves the original file", %{tmp_dir: dir} do
    path = Path.join(dir, "gradient.pdf")
    File.write!(path, "original")
    invalid = String.replace(@art, ~s(stop-opacity="0"), ~s(stop-opacity="-.1"))

    assert_raise ArgumentError, ~r/stop color, offset or opacity/, fn ->
      PDF.write_stream!(path, fn doc ->
        doc |> PDF.svg(0, 0, @art, 240) |> PDF.add_page() |> PDF.svg(0, 0, invalid, 240)
      end)
    end

    assert File.read!(path) == "original"
    assert File.ls!(dir) == ["gradient.pdf"]
  end

  @tag :reader
  @tag :tmp_dir
  test "both writers blend vector strokes and fills across placements and page sizes", %{
    tmp_dir: dir
  } do
    opts = [size: {480, 360}, margin: 0, tagged: true]

    build = fn doc ->
      doc
      |> PDF.svg(0, 0, @art, 480, alt: "Samples")
      |> PDF.add_page(size: {260, 200})
      |> PDF.register_component(:art, {240, 180}, &PDF.svg(&1, 0, 0, @art, 240))
      |> PDF.component(10, 10, :art, alt: "Samples")
    end

    buffered = Path.join(dir, "buffered.pdf")
    stream = Path.join(dir, "stream.pdf")
    PDF.write!(buffered, build.(PDF.new(opts)))
    PDF.write_stream!(stream, opts, build)
    {:ok, chunks} = PDF.stream_to([], fn chunks, data -> {:ok, [data | chunks]} end, opts, build)
    assert IO.iodata_to_binary(Enum.reverse(chunks)) == File.read!(stream)

    {out, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_svg_gradients.py"), buffered, stream],
        stderr_to_stdout: true
      )

    assert status == 0, out
  end
end
