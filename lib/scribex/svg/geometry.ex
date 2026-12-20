defmodule Scribex.SVG.Geometry do
  @moduledoc false
  alias Scribex.{Graphics, Layout}
  alias Scribex.SVG.Path

  @shapes %{
    "g" => [],
    "rect" => ~w(x y width height rx ry),
    "ellipse" => ~w(cx cy rx ry),
    "circle" => ~w(cx cy r),
    "line" => ~w(x1 y1 x2 y2),
    "polygon" => ["points"],
    "polyline" => ["points"],
    "path" => ["d"]
  }

  def split(name, attrs) do
    keys = @shapes[name] || raise ArgumentError, "unsupported SVG element <#{name}>"
    Map.split(attrs, keys)
  end

  def matrix(nil), do: nil
  def matrix(value), do: Graphics.matrix(transform(value))

  def transform(value) do
    case Regex.run(~r/\A(translate|scale|rotate)\s*\(([^()]*)\)\z/, value) do
      [_, kind, args] ->
        case {kind, Path.numbers(args)} do
          {"translate", [x]} -> [translate: {x, 0}]
          {"translate", [x, y]} -> [translate: {x, y}]
          {"scale", [s]} -> [scale: s]
          {"scale", [x, y]} -> [scale: {x, y}]
          {"rotate", [a]} -> [rotate: a]
          {"rotate", [a, x, y]} -> [rotate: a, origin: {x, y}]
          _ -> raise ArgumentError, "invalid SVG transform arguments"
        end

      nil ->
        raise ArgumentError, "unsupported SVG transform"
    end
  end

  defp required(attrs, key), do: attrs[key] || raise(ArgumentError, "missing SVG #{key}")
  defp size(attrs, key), do: Layout.positive!(Path.number(required(attrs, key)), key)
  defp coord(attrs, key), do: Path.number(Map.get(attrs, key, "0"))

  def shape("rect", a) do
    {x, y} = {coord(a, "x"), coord(a, "y")}
    {w, h} = {size(a, "width"), size(a, "height")}
    rx = radius(a["rx"] || a["ry"] || "0")
    ry = radius(a["ry"] || a["rx"] || "0")

    if rx != ry or rx * 2 > min(w, h),
      do: raise(ArgumentError, "SVG rect needs equal corner radii fitting both sides")

    # SVG starts at the top and proceeds clockwise, which sets the dash origin.
    if rx > 0,
      do: Layout.rounded_rect_commands(x, y, w, h, rx),
      else: [
        {:move_to, x, y},
        {:line_to, x + w, y},
        {:line_to, x + w, y + h},
        {:line_to, x, y + h},
        :close
      ]
  end

  def shape(name, a) when name in ["circle", "ellipse"] do
    {rx, ry} =
      if name == "circle" do
        r = size(a, "r")
        {r, r}
      else
        {size(a, "rx"), size(a, "ry")}
      end

    Layout.ellipse_commands(coord(a, "cx"), coord(a, "cy"), rx, ry, :right)
  end

  def shape("line", a) do
    [
      {:move_to, coord(a, "x1"), coord(a, "y1")},
      {:line_to, coord(a, "x2"), coord(a, "y2")}
    ]
  end

  def shape(name, a) when name in ["polygon", "polyline"] do
    values = Path.numbers(required(a, "points"))

    minimum = if name == "polygon", do: 6, else: 4
    count = length(values)

    if rem(count, 2) != 0 or count < minimum,
      do: raise(ArgumentError, "invalid SVG #{name} points")

    [x, y | rest] = values
    lines = for [u, v] <- Enum.chunk_every(rest, 2), do: {:line_to, u, v}
    commands = [{:move_to, x, y} | lines]
    if(name == "polygon", do: commands ++ [:close], else: commands)
  end

  def shape("path", a), do: Path.parse(required(a, "d"))

  defp radius(value) do
    n = Path.number(value)
    if n < 0, do: raise(ArgumentError, "negative SVG corner radius")
    n
  end

  def transform_path(commands, nil), do: commands

  def transform_path(commands, [a, b, c, d, e, f]) do
    point = fn x, y -> {a * x + c * y + e, b * x + d * y + f} end

    Enum.map(commands, fn
      :close ->
        :close

      {cmd, x, y} ->
        {u, v} = point.(x, y)
        {cmd, u, v}

      {:curve_to, x1, y1, x2, y2, x, y} ->
        {p, q} = point.(x1, y1)
        {r, s} = point.(x2, y2)
        {u, v} = point.(x, y)
        {:curve_to, p, q, r, s, u, v}
    end)
  end

  # Object bounding boxes exclude the stroke. Cubic controls can lie well
  # outside the curve, so include only extrema inside each segment.
  def bounds(commands) do
    {_, _, box} = Enum.reduce(commands, {nil, nil, nil}, &extend/2)

    case box do
      nil -> {0, 0, 0, 0}
      {l, t, r, b} -> {l, t, r - l, b - t}
    end
  end

  defp extend({:move_to, x, y}, {_, _, box}), do: {{x, y}, {x, y}, box}
  defp extend(:close, {_, start, box}), do: {start, start, box}

  defp extend({:line_to, x, y}, {{x0, y0}, start, box}),
    do: {{x, y}, start, merge(box, [x0, x], [y0, y])}

  defp extend({:curve_to, u, v, s, t, x, y}, {{x0, y0}, start, box}),
    do: {{x, y}, start, merge(box, extrema(x0, u, s, x), extrema(y0, v, t, y))}

  defp merge(nil, xs, ys), do: {Enum.min(xs), Enum.min(ys), Enum.max(xs), Enum.max(ys)}
  defp merge({l, t, r, b}, xs, ys), do: merge(nil, [l, r | xs], [t, b | ys])

  defp extrema(p, q, r, s) do
    a = s - 3 * r + 3 * q - p
    b = 2 * (r - 2 * q + p)
    c = q - p

    values =
      for t <- roots(a, b, c), t > 0 and t < 1 do
        u = 1 - t
        u * u * u * p + 3 * u * u * t * q + 3 * u * t * t * r + t * t * t * s
      end

    [p, s | values]
  end

  defp roots(a, b, c) when a == 0, do: ratio(-c, b)

  defp roots(a, b, c) do
    delta = b * b - 4 * a * c

    if delta < 0 do
      []
    else
      # Avoid cancellation for a quadratic converted to a nearly linear derivative.
      sqrt = :math.sqrt(delta)
      q = if b < 0, do: (-b + sqrt) / 2, else: (-b - sqrt) / 2
      ratio(q, a) ++ ratio(c, q)
    end
  end

  # Only roots inside the segment matter. Avoid dividing by tiny coefficients
  # when the quotient would be outside the segment.
  defp ratio(n, d) when abs(n) < abs(d), do: [n / d]
  defp ratio(_, _), do: []
end
