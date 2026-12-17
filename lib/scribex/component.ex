defmodule Scribex.Component do
  @moduledoc false
  alias Scribex.Layout

  def register(%{group: {:positioned, _, _}}, _, _, _),
    do: raise(ArgumentError, "register components outside positioned drawing callbacks")

  def register(doc, key, {width, height}, draw) when is_function(draw, 1) do
    unless (is_atom(key) and key != nil) or (is_binary(key) and key != ""),
      do: raise(ArgumentError, "component key must be an atom or a nonempty string")

    if Map.has_key?(doc.components, key),
      do: raise(ArgumentError, "component already registered: #{inspect(key)}")

    Layout.positive!(width, :width)
    Layout.positive!(height, :height)

    canvas = %{
      doc
      | tagged: false,
        width: width,
        height: height,
        left: 0,
        top: 0,
        cursor: 0,
        header: {0, nil},
        footer: {0, nil},
        columns: nil,
        output: nil,
        finished: [],
        links: [],
        marks: [],
        ops: [],
        component_refs: MapSet.new()
    }

    drawn = Layout.draw_positioned(canvas, 0, fn page, _, _ -> draw.(page) end, "component")

    form = %{
      tag: "Component#{map_size(doc.components) + 1}",
      width: width,
      height: height,
      commands: Enum.reverse(drawn.ops),
      dependencies: Enum.sort(drawn.component_refs)
    }

    page = Layout.copy_resources(doc, drawn)
    %{page | components: Map.put(doc.components, key, form)}
  end

  def register(_, _, _, _),
    do: raise(ArgumentError, "expected {width, height} and a one-argument drawing callback")

  def place(doc, x, y, key, opts) when is_number(x) and is_number(y) do
    form =
      Map.get(doc.components, key) || raise(ArgumentError, "unknown component #{inspect(key)}")

    opts = Keyword.validate!(opts, width: form.width)
    scale = Layout.positive!(opts[:width], :width) / form.width
    factor = Layout.number(scale)
    if factor == "0.0", do: raise(ArgumentError, "component scale rounds to zero")

    doc =
      if doc.component_refs do
        %{doc | component_refs: MapSet.put(doc.component_refs, form.tag)}
      else
        doc
      end

    Layout.op(doc, [
      "q ",
      factor,
      " 0 0 ",
      factor,
      " ",
      Layout.number(x),
      " ",
      Layout.number(doc.height - y - scale * form.height),
      " cm /",
      form.tag,
      " Do Q\n"
    ])
  end

  def place(_, _, _, _, _), do: raise(ArgumentError, "component coordinates must be numbers")
end
