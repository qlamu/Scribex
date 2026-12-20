defmodule Scribex.SVG do
  @moduledoc false
  alias Scribex.{Graphics, Image, Layout, Theme}
  alias Scribex.SVG.{Dash, Definitions, Geometry, Gradient, Path, XML}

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
        {min_x, min_y, vw, vh} = box = viewport(root)
        {drawing, defs} = Definitions.collect(attributes, children, box, style.color)
        {clip_ref, attrs} = Map.pop(attrs, "clip-path")
        style = style(attrs, Map.put(style, :defs, defs))
        {{left, top, w, _}, clip} = Image.placement(x, y, width, vw, vh, options)
        scale = w / vw
        transform = [translate: {left - min_x * scale, top - min_y * scale}, scale: scale]

        Graphics.clip(doc, clip, fn page ->
          Graphics.transform(page, transform, fn canvas ->
            Definitions.clipped(canvas, Definitions.clip_ref(clip_ref, defs), nil, fn page ->
              render(page, drawing, style)
            end)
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
      {transform, attrs} = Map.pop(attrs, "transform")
      {clip_ref, attrs} = Map.pop(attrs, "clip-path")
      clip = Definitions.clip_ref(clip_ref, inherited.defs)
      {geometry, attrs} = Geometry.split(name, attrs)
      style = style(attrs, inherited)

      draw = fn canvas ->
        element(canvas, name, geometry, nested, style, clip)
      end

      if transform,
        do: Graphics.transform(page, Geometry.transform(transform), draw),
        else: draw.(page)
    end)
  end

  defp element(page, "g", _, children, style, clip) do
    Definitions.clipped(page, clip, nil, &render(&1, children, style))
  end

  defp element(page, name, geometry, [], style, clip) do
    commands = Geometry.shape(name, geometry)
    style = if name == "line", do: %{style | fill: nil}, else: style
    style = if style.weight == 0, do: %{style | stroke: nil}, else: style

    bounds =
      if Gradient.fill_bounds?(style.fill) or is_map(style.stroke) or match?(%{box: true}, clip),
        do: Geometry.bounds(commands)

    Definitions.clipped(page, clip, bounds, fn canvas ->
      paint(canvas, commands, style, bounds)
    end)
  end

  defp element(_, name, _, _, _, _),
    do: raise(ArgumentError, "SVG <#{name}> cannot have children")

  defp style(attrs, inherited) do
    Enum.reduce(attrs, inherited, fn
      {"id", _}, s ->
        s

      {"fill", "url(" <> _ = value}, s ->
        %{s | fill: Definitions.fetch!(value, s.defs, :gradient)}

      {"fill", value}, s ->
        %{s | fill: Gradient.color(value, s.color)}

      {"stroke", "url(" <> _ = value}, s ->
        %{s | stroke: Definitions.fetch!(value, s.defs, :gradient)}

      {"stroke", value}, s ->
        %{s | stroke: Gradient.color(value, s.color)}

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

  defp paint(doc, _, %{fill: nil, stroke: nil}, _), do: doc

  defp paint(doc, commands, s, bounds) do
    alpha = [
      fill_opacity: Gradient.opacity(s.fill, s.fill_opacity),
      stroke_opacity: Gradient.opacity(s.stroke, s.stroke_opacity)
    ]

    Graphics.opacity(doc, alpha, fn page ->
      dash = if s.stroke, do: Dash.command(s.dash, s.offset), else: []
      path = if s.fill || is_binary(s.stroke), do: Layout.path(page, commands)

      # Each gradient owns its mask. Restore the graphics state between
      # the interior and outline, even when both use the same gradient.
      {page, fill} =
        case s.fill do
          %{kind: :gradient} = gradient ->
            {Gradient.fill(page, path, gradient, bounds, s.evenodd), nil}

          solid ->
            {page, solid}
        end

      case s.stroke do
        %{kind: :gradient} = gradient ->
          page =
            if fill, do: Layout.paint_solid(page, path, fill, nil, s.weight, [], s), else: page

          Gradient.stroke(page, commands, gradient, bounds, s, dash)

        nil when is_nil(fill) ->
          page

        solid ->
          Layout.paint_solid(page, path, fill, solid, s.weight, dash, s)
      end
    end)
  end
end
