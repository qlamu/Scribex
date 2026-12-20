defmodule Scribex.SVG.Definitions do
  @moduledoc false
  alias Scribex.{Graphics, Layout}
  alias Scribex.SVG.{Geometry, Gradient}

  @id ~r/\A[A-Za-z_][A-Za-z0-9_.-]{0,127}\z/
  @url ~r/\Aurl\(\s*#([A-Za-z_][A-Za-z0-9_.-]{0,127})\s*\)\z/
  @max_commands 65_536

  # Compile each root-level definition once, including unused definitions.
  # Resolve forward references without inserting XML into the drawing tree.
  def collect(attrs, children, viewport, color) do
    {blocks, drawing} = Enum.split_with(children, fn {name, _, _} -> name == "defs" end)

    items =
      Enum.flat_map(blocks, fn {_, attrs, items} ->
        only!(attrs, ["id"])
        items
      end)

    if length(items) > 128, do: raise(ArgumentError, "SVG exceeds 128 definitions")
    if items != [], do: unique_ids([{"svg", attrs, children}], MapSet.new())

    raw =
      Map.new(items, fn {_, attrs, _} = item ->
        id = attrs["id"]

        unless id && Regex.match?(@id, id),
          do: raise(ArgumentError, "missing or invalid SVG definition id")

        {id, item}
      end)

    defs =
      Map.new(raw, fn
        {id, {"clipPath", attrs, shapes}} ->
          {id, clip(attrs, shapes)}

        {id, {kind, _, _}} when kind in ["linearGradient", "radialGradient"] ->
          {attrs, stops} = template(raw, kind, id, [])
          {id, Gradient.parse(kind, attrs, stops, viewport, color)}

        _ ->
          raise ArgumentError, "unsupported SVG definition"
      end)

    if items != [], do: budget([{"svg", attrs, drawing}], defs, @max_commands)
    {drawing, defs}
  end

  defp unique_ids(nodes, seen) do
    Enum.reduce(nodes, seen, fn {_, attrs, children}, seen ->
      id = attrs["id"]
      if id && MapSet.member?(seen, id), do: raise(ArgumentError, "duplicate SVG id")
      unique_ids(children, if(id, do: MapSet.put(seen, id), else: seen))
    end)
  end

  defp template(raw, kind, id, seen) do
    if id in seen, do: raise(ArgumentError, "cyclic SVG gradient reference")
    if length(seen) >= 8, do: raise(ArgumentError, "SVG gradient chain exceeds 8 definitions")

    case raw[id] do
      {^kind, attrs, stops} ->
        case Map.pop(attrs, "href") do
          {nil, attrs} ->
            {attrs, stops}

          {"#" <> parent, attrs} ->
            {base, inherited} = template(raw, kind, parent, [id | seen])
            {Map.merge(base, attrs), if(stops == [], do: inherited, else: stops)}

          _ ->
            raise ArgumentError, "SVG gradient href must be a local #id"
        end

      _ ->
        raise ArgumentError, "missing or incompatible SVG gradient template"
    end
  end

  defp budget(nodes, defs, remaining) do
    Enum.reduce(nodes, remaining, fn {_, attrs, children}, left ->
      clip = clip_ref(attrs["clip-path"], defs)
      left = if clip, do: left - clip.cost, else: left
      if left < 0, do: raise(ArgumentError, "SVG exceeds 65536 expanded clip commands")
      budget(children, defs, left)
    end)
  end

  defp only!(attrs, keys) do
    if map_size(Map.drop(attrs, keys)) != 0,
      do: raise(ArgumentError, "unsupported SVG definition attribute")
  end

  defp clip(attrs, shapes) do
    only!(attrs, ~w(id clipPathUnits clip-rule transform))
    units = Map.get(attrs, "clipPathUnits", "userSpaceOnUse")

    unless units in ["userSpaceOnUse", "objectBoundingBox"] and shapes != [],
      do: raise(ArgumentError, "invalid SVG clipPath units or empty clipPath")

    # Nonzero winding implements the union of clockwise primitives. Arbitrary
    # paths can wind in opposite directions and must stand alone.
    rule = Map.get(attrs, "clip-rule", "nonzero")
    unless rule in ["evenodd", "nonzero"], do: raise(ArgumentError, "invalid SVG clip-rule")
    multiple = length(shapes) > 1
    parts = Enum.map(shapes, &clip_shape(&1, rule, multiple))

    commands =
      Enum.flat_map(parts, &elem(&1, 0))
      |> Geometry.transform_path(Geometry.matrix(attrs["transform"]))

    %{
      kind: :clip,
      box: units == "objectBoundingBox",
      commands: commands,
      evenodd: elem(hd(parts), 1),
      cost: length(commands)
    }
  end

  defp clip_shape({name, attrs, []}, rule, multiple) when name != "g" do
    {geometry, opts} = Geometry.split(name, attrs)
    only!(opts, ~w(id clip-rule transform))
    rule = Map.get(opts, "clip-rule", rule)
    unless rule in ["evenodd", "nonzero"], do: raise(ArgumentError, "invalid SVG clip-rule")
    matrix = Geometry.matrix(opts["transform"])

    if multiple and (name not in ["rect", "circle", "ellipse"] or matrix != nil),
      do:
        raise(
          ArgumentError,
          "multiple SVG clip shapes require untransformed rectangles, circles or ellipses"
        )

    commands = Geometry.transform_path(Geometry.shape(name, geometry), matrix)
    {commands, not multiple and rule == "evenodd"}
  end

  defp clip_shape(_, _, _), do: raise(ArgumentError, "unsupported SVG clipPath child")

  def clip_ref(value, _) when value in [nil, "none"], do: nil
  def clip_ref(value, defs), do: fetch!(value, defs, :clip)

  def fetch!(value, defs, kind) do
    with [_, id] <- Regex.run(@url, value),
         %{kind: ^kind} = definition <- defs[id] do
      definition
    else
      _ -> raise ArgumentError, "expected a local SVG #{kind} reference to a matching definition"
    end
  end

  def clipped(doc, nil, _, draw), do: draw.(doc)

  def clipped(_, %{box: true}, nil, _),
    do: raise(ArgumentError, "SVG objectBoundingBox clips require an individual shape")

  def clipped(doc, clip, bounds, draw) do
    commands =
      if clip.box do
        {x, y, w, h} = bounds
        Geometry.transform_path(clip.commands, [w, 0, 0, h, x, y])
      else
        clip.commands
      end

    Graphics.clip_path(doc, Layout.path(doc, commands), clip.evenodd, draw)
  end
end
