defmodule Scribex.Graphics do
  @moduledoc false
  alias Scribex.Layout

  def transform(doc, opts, draw) do
    scoped(doc, [numbers(matrix(opts, doc.height)), " cm "], draw, "transform")
  end

  # Without a page height, keep the matrix in top-left SVG coordinates.
  def matrix(opts, height \\ nil) do
    opts = Keyword.validate!(opts, translate: {0, 0}, origin: {0, 0}, scale: 1, rotate: 0)
    {tx, ty} = pair!(opts[:translate])
    {ox, oy} = pair!(opts[:origin])

    {sx, sy} =
      case opts[:scale] do
        n when is_number(n) -> {n, n}
        pair -> pair!(pair)
      end

    unless is_number(opts[:rotate]), do: raise(ArgumentError, "rotate must be degrees")
    angle = opts[:rotate] * :math.pi() / 180
    cos = :math.cos(angle)
    # Conjugate the top-left transform by PDF's vertical axis flip.
    direction = if height, do: -1, else: 1
    py = if height, do: height - oy, else: oy
    sin = direction * :math.sin(angle)
    a = sx * cos
    b = sx * sin
    c = -sy * sin
    d = sy * cos
    e = ox + tx - a * ox - c * py
    f = py + direction * ty - b * ox - d * py

    if abs(sx) < 0.00001 or abs(sy) < 0.00001,
      do: raise(ArgumentError, "scale must be nonzero at PDF precision")

    [a, b, c, d, e, f]
  end

  def clip(doc, shape, draw) do
    clip_path(doc, path(doc, shape), false, draw)
  end

  def clip_path(doc, path, evenodd, draw) do
    scoped(doc, [path, if(evenodd, do: "W* n ", else: "W n ")], draw, "clip")
  end

  defp scoped(doc, command, draw, name) when is_function(draw, 1) do
    doc
    |> Layout.op(["q ", command])
    |> Layout.draw_positioned(doc.cursor, fn page, _, _ -> draw.(page) end, name)
    |> Layout.op("Q\n")
  end

  defp scoped(_, _, _, name), do: raise(ArgumentError, "#{name} expects a one-argument callback")

  def path(doc, {:rect, x, y, w, h}) do
    pair!({x, y})
    Layout.rect_path(doc, x, y, Layout.positive!(w, :width), Layout.positive!(h, :height))
  end

  def path(doc, {:rounded_rect, x, y, w, h, radius}) do
    pair!({x, y})
    Layout.positive!(w, :width)
    Layout.positive!(h, :height)
    Layout.positive!(radius, :radius)

    if 2 * radius > min(w, h),
      do: raise(ArgumentError, "corner radius exceeds half the shorter side")

    Layout.rounded_rect_path(doc, x, y, w, h, radius)
  end

  def path(doc, {:circle, x, y, r}), do: path(doc, {:ellipse, x, y, r, r})

  def path(doc, {:ellipse, x, y, rx, ry}) do
    pair!({x, y})
    Layout.ellipse_path(doc, x, y, Layout.positive!(rx, :rx), Layout.positive!(ry, :ry))
  end

  def path(doc, commands), do: Layout.path(doc, commands)

  defp pair!({x, y}) when is_number(x) and is_number(y), do: {x, y}
  defp pair!(_), do: raise(ArgumentError, "expected a numeric {x, y} pair")

  def opacity(doc, opts, draw) do
    alpha = opacity!(Keyword.get(opts, :opacity, 1))
    fill = opacity!(Keyword.get(opts, :fill_opacity, alpha))
    stroke = opacity!(Keyword.get(opts, :stroke_opacity, alpha))

    if fill == 1 and stroke == 1 do
      draw.(doc)
    else
      {doc, tag} = register_state(doc, {fill, stroke})
      doc |> Layout.op(["q /", tag, " gs "]) |> draw.() |> Layout.op("Q\n")
    end
  end

  def register_state(doc, key) do
    tag = Map.get_lazy(doc.opacities, key, fn -> "GS#{map_size(doc.opacities) + 1}" end)
    {%{doc | opacities: Map.put(doc.opacities, key, tag)}, tag}
  end

  defp opacity!(n) when is_number(n) and n >= 0 and n <= 1, do: n * 1.0
  defp opacity!(_), do: raise(ArgumentError, "opacity must be between 0 and 1")

  def fill(doc, nil), do: {doc, nil}
  def fill(doc, false), do: {doc, nil}

  def fill(doc, {:linear, from, to, colors}) do
    {x1, y1} = pair!(from)
    {x2, y2} = pair!(to)
    if from == to, do: raise(ArgumentError, "linear gradient needs two different points")
    shading(doc, 2, [x1, doc.height - y1, x2, doc.height - y2], colors)
  end

  def fill(doc, {:radial, from, to, colors}) do
    first = circle!(doc, from)
    last = circle!(doc, to)

    if first == last or (elem(from, 2) == 0 and elem(to, 2) == 0),
      do: raise(ArgumentError, "radial gradient needs distinct circles and a positive radius")

    shading(doc, 3, first ++ last, colors)
  end

  def fill(doc, color), do: {doc, Scribex.Theme.ink(doc.theme, color)}

  defp circle!(doc, {x, y, r}) when is_number(x) and is_number(y) and is_number(r) and r >= 0,
    do: [x, doc.height - y, r]

  defp circle!(_, _),
    do: raise(ArgumentError, "expected a gradient circle {x, y, nonnegative radius}")

  defp shading(doc, type, coords, [_, _ | _] = colors) when is_list(colors) do
    register_shading(doc, type, coords, Enum.map(colors, &Scribex.Theme.ink(doc.theme, &1)))
  end

  defp shading(_, _, _, _), do: raise(ArgumentError, "a gradient needs at least two colors")

  def register_shading(doc, type, coords, colors) do
    key = {type, numbers(coords), colors}
    tag = Map.get_lazy(doc.shadings, key, fn -> "Sh#{map_size(doc.shadings) + 1}" end)
    {%{doc | shadings: Map.put(doc.shadings, key, tag)}, {:shading, tag}}
  end

  def numbers(list), do: Enum.map_join(list, " ", &Layout.number/1)
end
