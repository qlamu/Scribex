defmodule Scribex.SVG.Gradient do
  @moduledoc false
  alias Scribex.{Graphics, Layout}
  alias Scribex.SVG.{Geometry, Path}

  def parse(kind, attrs, children, {_, _, width, height}, current) do
    units = Map.get(attrs, "gradientUnits", "objectBoundingBox")

    unless units in ["userSpaceOnUse", "objectBoundingBox"] and
             attrs["spreadMethod"] in [nil, "pad"],
           do: raise(ArgumentError, "unsupported SVG gradient units or spread method")

    box = units == "objectBoundingBox"
    axes = if box, do: {1, 1}, else: {width, height}
    coords = Map.drop(attrs, ~w(id gradientUnits spreadMethod gradientTransform))
    {type, values} = coordinates(kind, coords, axes)
    {stops, alpha} = stops(children, current)
    transform = Geometry.matrix(attrs["gradientTransform"])

    %{
      kind: :gradient,
      type: type,
      coords: values,
      box: box,
      stops: stops,
      transform: transform,
      alpha: alpha
    }
  end

  defp coordinates("linearGradient", coords, {w, h}) do
    only!(coords, ~w(x1 y1 x2 y2))
    x1 = coordinate(coords["x1"], w, 0)
    y1 = coordinate(coords["y1"], h, 0)
    x2 = coordinate(coords["x2"], w, w)
    y2 = coordinate(coords["y2"], h, 0)

    if {x1, y1} == {x2, y2},
      do: raise(ArgumentError, "SVG linear gradient needs distinct endpoints")

    {2, [x1, y1, x2, y2]}
  end

  defp coordinates("radialGradient", coords, {w, h}) do
    only!(coords, ~w(cx cy r fx fy))
    cx = coordinate(coords["cx"], w, w / 2)
    cy = coordinate(coords["cy"], h, h / 2)
    fx = coordinate(coords["fx"], w, cx)
    fy = coordinate(coords["fy"], h, cy)
    diagonal = :math.sqrt((w * w + h * h) / 2)
    r = coordinate(coords["r"], diagonal, diagonal / 2)

    if r < 0.00001 or (cx - fx) * (cx - fx) + (cy - fy) * (cy - fy) >= r * r,
      do:
        raise(ArgumentError, "SVG radial gradient needs a positive radius and an interior focus")

    {3, [fx, fy, 0, cx, cy, r]}
  end

  defp only!(attrs, keys) do
    if map_size(Map.drop(attrs, keys)) != 0,
      do: raise(ArgumentError, "unsupported SVG gradient attribute")
  end

  # Check for collapsed axes and radii at the precision written to the PDF.
  defp coordinate(raw, scale, default) do
    n = length_value(raw, scale, default)
    if abs(n) > 1_000_000, do: raise(ArgumentError, "SVG gradient coordinate out of range")
    Float.round(n * 1.0, 5)
  end

  defp length_value(nil, _, default), do: default

  defp length_value(raw, scale, _) do
    value = String.trim(raw)

    if String.ends_with?(value, "%"),
      do: Path.number(String.replace_suffix(value, "%", "")) * scale / 100,
      else: Path.number(value)
  end

  defp stops(children, current) when length(children) in 2..64 do
    parsed =
      Enum.map(children, fn
        {"stop", attrs, []} ->
          only!(attrs, ~w(id offset stop-color stop-opacity))
          offset = length_value(attrs["offset"], 1, 0)
          alpha = length_value(attrs["stop-opacity"], 1, 1)
          color = color(Map.get(attrs, "stop-color", "black"), current)

          unless offset >= 0 and offset <= 1 and alpha >= 0 and alpha <= 1 and color != nil,
            do: raise(ArgumentError, "invalid SVG stop color, offset or opacity")

          {offset, color, alpha}

        _ ->
          raise(ArgumentError, "expected SVG gradient stops")
      end)

    [{_, first, alpha} | _] = parsed
    {_, last, _} = List.last(parsed)

    stops =
      Enum.map(parsed, fn {offset, color, opacity} ->
        if opacity != alpha, do: raise(ArgumentError, "SVG gradient stops need uniform opacity")
        {offset, color}
      end)

    unless Enum.sort_by(stops, &elem(&1, 0)) == stops,
      do: raise(ArgumentError, "SVG gradient offsets must be nondecreasing")

    # Pad the domain and omit zero-width intervals at hard color changes.
    stops = Enum.map(stops, fn {offset, color} -> {Float.round(offset * 1.0, 5), color} end)
    pairs = Enum.chunk_every([{0, first} | stops] ++ [{1, last}], 2, 1, :discard)
    intervals = for [{lo, a}, {hi, b}] <- pairs, hi > lo, do: {hi, a, b}
    {{:stops, intervals}, alpha}
  end

  defp stops(_, _), do: raise(ArgumentError, "SVG gradients need 2 to 64 stops")

  def color("none", _), do: nil
  def color("currentColor", current), do: current
  def color("black", _), do: Layout.color("#000000")
  def color("white", _), do: Layout.color("#FFFFFF")
  def color(<<"#", r, g, b>>, _), do: Layout.color(<<"#", r, r, g, g, b, b>>)
  def color(<<"#", _::binary-size(6)>> = hex, _), do: Layout.color(hex)
  def color(_, _), do: raise(ArgumentError, "unsupported SVG paint")

  # Clip in shape coordinates first. Mapping the unit box afterwards keeps
  # diagonals and elliptical radial gradients correct on non-square shapes.
  def paint(doc, path, gradient, bounds, evenodd) do
    {x, y, w, h} = if gradient.box, do: bounds, else: {0, 0, 1, 1}

    if w < 0.00001 or h < 0.00001 do
      doc
    else
      {doc, {:shading, tag}} =
        Graphics.register_shading(doc, gradient.type, gradient.coords, gradient.stops)

      matrix = Graphics.numbers([w, 0, 0, -h, x, doc.height - y])

      transform =
        if gradient.transform, do: [Graphics.numbers(gradient.transform), " cm "], else: []

      Layout.op(doc, [
        "q ",
        path,
        if(evenodd, do: "W* n ", else: "W n "),
        matrix,
        " cm ",
        transform,
        "/",
        tag,
        " sh Q\n"
      ])
    end
  end
end
