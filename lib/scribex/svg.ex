defmodule Scribex.SVG do
  @moduledoc false
  alias Scribex.{Graphics, Image, Layout, Theme}
  alias Scribex.SVG.{Dash, Path, XML}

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

  def draw(doc, x, y, bytes, width, opts) do
    unless is_number(x) and is_number(y),
      do: raise(ArgumentError, "SVG coordinates must be numbers")

    Layout.positive!(width, :width)
    unless Keyword.keyword?(opts), do: raise(ArgumentError, "expected SVG keyword options")
    opts = Keyword.validate!(opts, [:height, :fit, :align, :valign, :radius, color: "#000000"])
    {color, opts} = Keyword.pop(opts, :color)
    options = Image.options!(doc, opts)

    style = %{
      color: Theme.ink(doc.theme, color),
      fill: Layout.color("#000000"),
      stroke: nil,
      weight: 1,
      dash: nil,
      offset: 0,
      cap: 0,
      join: 0,
      evenodd: false,
      fill_opacity: 1,
      stroke_opacity: 1
    }

    case XML.parse(bytes) do
      {"svg", attributes, children} ->
        {root, attrs} = Map.split(attributes, ~w(xmlns viewBox width height version))
        {min_x, min_y, vw, vh} = viewport(root)
        {{left, top, w, _}, clip} = Image.placement(x, y, width, vw, vh, options)
        scale = w / vw
        transform = [translate: {left - min_x * scale, top - min_y * scale}, scale: scale]

        Graphics.clip(doc, clip, fn page ->
          Graphics.transform(page, transform, fn canvas ->
            render(canvas, children, style(attrs, style))
          end)
        end)

      _ ->
        raise ArgumentError, "expected an <svg> root"
    end
  end

  defp viewport(attrs) do
    unless attrs["xmlns"] in [nil, "http://www.w3.org/2000/svg"],
      do: raise(ArgumentError, "invalid SVG namespace")

    width = dimension(attrs["width"])
    height = dimension(attrs["height"])

    case attrs["viewBox"] do
      nil when is_number(width) and is_number(height) ->
        {0, 0, width, height}

      nil ->
        raise ArgumentError, "SVG needs a viewBox or width and height"

      box ->
        case Path.numbers(box) do
          [x, y, w, h] when w >= 0.00001 and h >= 0.00001 -> {x, y, w, h}
          _ -> raise ArgumentError, "invalid SVG viewBox"
        end
    end
  end

  defp dimension(nil), do: nil

  defp dimension(value) do
    n = value |> String.replace_suffix("px", "") |> Path.number()
    if n < 0.00001, do: raise(ArgumentError, "invalid SVG dimension")
    n
  end

  defp render(doc, children, inherited) do
    Enum.reduce(children, doc, fn {name, attrs, nested}, page ->
      keys = @shapes[name] || raise ArgumentError, "unsupported SVG element <#{name}>"
      {transform, attrs} = Map.pop(attrs, "transform")
      {geometry, attrs} = Map.split(attrs, keys)
      style = style(attrs, inherited)

      draw = fn canvas ->
        cond do
          name == "g" ->
            render(canvas, nested, style)

          nested != [] ->
            raise ArgumentError, "SVG <#{name}> cannot have children"

          true ->
            path = shape(canvas, name, geometry)
            paint(canvas, path, if(name == "line", do: %{style | fill: nil}, else: style))
        end
      end

      if transform, do: Graphics.transform(page, transform(transform), draw), else: draw.(page)
    end)
  end

  defp transform(value) do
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

  defp style(attrs, inherited) do
    Enum.reduce(attrs, inherited, fn
      {"id", _}, s ->
        s

      {"fill", value}, s ->
        %{s | fill: color(value, s)}

      {"stroke", value}, s ->
        %{s | stroke: color(value, s)}

      {"stroke-width", value}, s ->
        %{s | weight: nonnegative(value)}

      {"stroke-dasharray", value}, s ->
        %{s | dash: Dash.parse(value)}

      {"stroke-dashoffset", value}, s ->
        %{s | offset: Dash.offset(value)}

      {"fill-opacity", value}, s ->
        %{s | fill_opacity: opacity(value)}

      {"stroke-opacity", value}, s ->
        %{s | stroke_opacity: opacity(value)}

      {"fill-rule", rule}, s when rule in ["evenodd", "nonzero"] ->
        %{s | evenodd: rule == "evenodd"}

      {"stroke-linecap", cap}, s when cap in ["butt", "round", "square"] ->
        %{s | cap: %{"butt" => 0, "round" => 1, "square" => 2}[cap]}

      {"stroke-linejoin", join}, s when join in ["miter", "round", "bevel"] ->
        %{s | join: %{"miter" => 0, "round" => 1, "bevel" => 2}[join]}

      {key, _}, _ ->
        raise ArgumentError, "unsupported SVG attribute or value for #{key}"
    end)
  end

  defp color("none", _), do: nil
  defp color("currentColor", style), do: style.color
  defp color("black", _), do: Layout.color("#000000")
  defp color("white", _), do: Layout.color("#FFFFFF")
  defp color(<<"#", r, g, b>>, _), do: Layout.color(<<"#", r, r, g, g, b, b>>)
  defp color(<<"#", _::binary-size(6)>> = hex, _), do: Layout.color(hex)
  defp color(_, _), do: raise(ArgumentError, "unsupported SVG paint")

  defp opacity(value) do
    n = nonnegative(value)
    if n > 1, do: raise(ArgumentError, "SVG opacity must be between 0 and 1")
    n
  end

  defp nonnegative(value) do
    n = Path.number(value)
    if n < 0, do: raise(ArgumentError, "expected a nonnegative SVG length or opacity")
    n
  end

  defp paint(doc, path, s) do
    stroke = if s.weight > 0, do: s.stroke

    if s.fill || stroke do
      Graphics.opacity(
        doc,
        [fill_opacity: s.fill_opacity, stroke_opacity: s.stroke_opacity],
        fn page ->
          dash = if stroke, do: Dash.command(s.dash, s.offset), else: []
          Layout.paint_solid(page, path, s.fill, stroke, s.weight, dash, s)
        end
      )
    else
      doc
    end
  end

  defp required(attrs, key), do: attrs[key] || raise(ArgumentError, "missing SVG #{key}")
  defp size(attrs, key), do: Layout.positive!(Path.number(required(attrs, key)), key)
  defp coord(attrs, key), do: Path.number(Map.get(attrs, key, "0"))

  defp shape(doc, "rect", a) do
    {x, y} = {coord(a, "x"), coord(a, "y")}
    {w, h} = {size(a, "width"), size(a, "height")}
    rx = nonnegative(a["rx"] || a["ry"] || "0")
    ry = nonnegative(a["ry"] || a["rx"] || "0")

    if rx != ry or rx * 2 > min(w, h),
      do: raise(ArgumentError, "SVG rect needs equal corner radii fitting both sides")

    # SVG starts at the top and proceeds clockwise, which sets the dash origin.
    if rx > 0,
      do: Layout.rounded_rect_path(doc, x, y, w, h, rx),
      else: Layout.rect_path(doc, x, y + h, w, -h)
  end

  defp shape(doc, name, a) when name in ["circle", "ellipse"] do
    {rx, ry} =
      if name == "circle" do
        r = size(a, "r")
        {r, r}
      else
        {size(a, "rx"), size(a, "ry")}
      end

    Layout.ellipse_path(doc, coord(a, "cx"), coord(a, "cy"), rx, ry, :right)
  end

  defp shape(doc, "line", a) do
    Layout.path(doc, [
      {:move_to, coord(a, "x1"), coord(a, "y1")},
      {:line_to, coord(a, "x2"), coord(a, "y2")}
    ])
  end

  defp shape(doc, name, a) when name in ["polygon", "polyline"] do
    values = Path.numbers(required(a, "points"))

    minimum = if name == "polygon", do: 6, else: 4
    count = length(values)

    if rem(count, 2) != 0 or count < minimum,
      do: raise(ArgumentError, "invalid SVG #{name} points")

    [x, y | rest] = values
    lines = for [u, v] <- Enum.chunk_every(rest, 2), do: {:line_to, u, v}
    commands = [{:move_to, x, y} | lines]
    Layout.path(doc, if(name == "polygon", do: commands ++ [:close], else: commands))
  end

  defp shape(doc, "path", a), do: Layout.path(doc, Path.parse(required(a, "d")))
end
