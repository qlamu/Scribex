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

    unless Enum.sort_by(parsed, &elem(&1, 0)) == parsed,
      do: raise(ArgumentError, "SVG gradient offsets must be nondecreasing")

    # Use the same nonempty intervals for color and opacity, including at
    # repeated offsets (hard transitions) and padded endpoints.
    stops =
      Enum.map(parsed, fn {offset, color, alpha} ->
        {Float.round(offset * 1.0, 5), color, alpha}
      end)

    [{_, _, alpha} | _] = stops
    first = put_elem(hd(stops), 0, 0)
    last = put_elem(List.last(stops), 0, 1)
    pairs = Enum.chunk_every([first | stops] ++ [last], 2, 1, :discard)
    colors = for [{lo, a, _}, {hi, b, _}] <- pairs, hi > lo, do: {hi, a, b}

    opacity =
      if Enum.all?(stops, &(elem(&1, 2) == alpha)) do
        alpha
      else
        levels =
          for [{lo, _, a}, {hi, _, b}] <- pairs,
              hi > lo,
              do: {hi, Layout.number(a), Layout.number(b)}

        {:stops, levels}
      end

    {{:stops, colors}, opacity}
  end

  defp stops(_, _), do: raise(ArgumentError, "SVG gradients need 2 to 64 stops")

  def color("none", _), do: nil
  def color("currentColor", current), do: current
  def color("black", _), do: Layout.color("#000000")
  def color("white", _), do: Layout.color("#FFFFFF")
  def color(<<"#", r, g, b>>, _), do: Layout.color(<<"#", r, r, g, g, b, b>>)
  def color(<<"#", _::binary-size(6)>> = hex, _), do: Layout.color(hex)
  def color(_, _), do: raise(ArgumentError, "unsupported SVG paint")

  def opacity(%{alpha: alpha}, value) when is_number(alpha), do: alpha * value
  def opacity(_, value), do: value

  def fill_bounds?(%{box: true}), do: true
  def fill_bounds?(%{alpha: {:stops, _}}), do: true
  def fill_bounds?(_), do: false

  # Clip in shape coordinates before applying the gradient transform.
  def fill(doc, _, _, {_, _, w, h}, _) when w < 0.00001 or h < 0.00001, do: doc

  def fill(doc, path, gradient, bounds, evenodd) do
    with_shading(doc, gradient, bounds, fn doc, tag, space ->
      {doc, transform} = fill_transform(doc, gradient, space, bounds)

      Layout.op(doc, [
        "q ",
        path,
        if(evenodd, do: "W* n ", else: "W n "),
        transform,
        "/",
        tag,
        " sh Q\n"
      ])
    end)
  end

  defp fill_transform(doc, %{alpha: alpha} = gradient, {x, y, w, h}, _) when is_number(alpha) do
    matrix = Graphics.numbers([w, 0, 0, -h, x, doc.height - y])

    transform =
      if gradient.transform, do: [Graphics.numbers(gradient.transform), " cm "], else: []

    {doc, [matrix, " cm ", transform]}
  end

  defp fill_transform(doc, gradient, space, bounds) do
    matrix = matrix(gradient, space)
    {doc, mask} = mask(doc, gradient, matrix, bounds, 0)
    {doc, [local_origin(doc), mask, matrix, " cm "]}
  end

  def stroke(doc, commands, gradient, bounds, style, dash) do
    with_shading(doc, gradient, bounds, fn doc, tag, space ->
      matrix = matrix(gradient, space)

      # PDF miter limit 4 allows joins up to two stroke widths from the path.
      pad = 2 * style.weight + 1
      {doc, mask} = mask(doc, gradient, matrix, bounds, pad)

      body =
        IO.iodata_to_binary([
          "/Pattern CS /Ink SCN ",
          Layout.stroke_style(style.weight, dash, style),
          Layout.path(%{height: 0}, commands),
          "S\n"
        ])

      key = {tag, matrix, box(bounds, pad), body}

      name =
        Map.get_lazy(doc.gradient_strokes, key, fn ->
          "Stroke#{map_size(doc.gradient_strokes) + 1}"
        end)

      doc = %{doc | gradient_strokes: Map.put(doc.gradient_strokes, key, name)}
      Layout.op(doc, ["q ", local_origin(doc), mask, "/", name, " Do Q\n"])
    end)
  end

  # Stroke width does not contribute to SVG object bounding boxes. A flat
  # line can still be stroked in user space, but has no area to fill or mask.
  defp with_shading(doc, gradient, bounds, draw) do
    space = if gradient.box, do: bounds, else: {0, 0, 1, 1}
    {_, _, w, h} = space

    if w < 0.00001 or h < 0.00001 do
      doc
    else
      {doc, {:shading, tag}} =
        Graphics.register_shading(doc, gradient.type, gradient.coords, gradient.stops)

      draw.(doc, tag, space)
    end
  end

  # Keep forms and masks independent of the page height so they can be
  # shared across pages, headers and component placements.
  defp local_origin(doc), do: ["1 0 0 1 0 ", Layout.number(doc.height), " cm "]

  defp box({x, y, w, h}, pad), do: [x - pad, -y - h - pad, x + w + pad, -y + pad]

  defp matrix(gradient, {x, y, w, h}) do
    [a, b, c, d, e, f] = gradient.transform || [1, 0, 0, 1, 0, 0]
    axes = Enum.map([w * a, -h * b, w * c, -h * d], &Float.round(&1 * 1.0, 5))
    [xx, yx, xy, yy] = axes

    if xx * yy == xy * yx,
      do: raise(ArgumentError, "SVG gradient transform collapses at PDF precision")

    Graphics.numbers(axes ++ [x + w * e, -y - h * f])
  end

  defp mask(doc, %{alpha: alpha}, _, _, _) when is_number(alpha), do: {doc, []}

  defp mask(doc, gradient, matrix, bounds, pad) do
    shading = {gradient.type, Graphics.numbers(gradient.coords), gradient.alpha}
    key = {:mask, shading, matrix, Graphics.numbers(box(bounds, pad))}
    {doc, tag} = Graphics.register_state(doc, key)
    {doc, ["/", tag, " gs "]}
  end
end
