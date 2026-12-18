defmodule Scribex.Tagging do
  @moduledoc false

  @roles %{p: "P", h1: "H1", h2: "H2", h3: "H3", h4: "H4", h5: "H5", h6: "H6", artifact: nil}

  def validate!(tagged, lang) do
    unless is_boolean(tagged), do: raise(ArgumentError, "tagged must be boolean")

    unless is_nil(lang) or
             (is_binary(lang) and byte_size(lang) <= 63 and
                Regex.match?(~r/\A[A-Za-z]{2,8}(?:-[a-zA-Z0-9]{1,8})*\z/, lang)),
           do: raise(ArgumentError, "lang must be a language tag such as en or fr-CA")
  end

  def role!(opts, default \\ :p) do
    default = if default == :p and opts[:style] == :heading, do: :h1, else: default
    tag = Keyword.get(opts, :tag, default)

    unless Map.has_key?(@roles, tag),
      do: raise(ArgumentError, "tag must be :p, :h1 through :h6 or :artifact")

    tag
  end

  # Allocate identity before pagination. Independent columns are built in
  # reading order but their operations are merged in physical page order.
  # Only relative order matters. These keys never appear in the PDF.
  defp element(role, attrs \\ nil),
    do: {System.unique_integer([:positive, :monotonic]), role, attrs}

  def text(%{tagged: false}, _), do: nil
  def text(_, :artifact), do: nil
  def text(_, tag), do: [element(Map.fetch!(@roles, tag))]

  def table(%{tagged: true}, parent), do: [element("Table") | parent]
  def table(_, _), do: nil

  def rows(rows, nil, _), do: rows

  def rows(rows, table, header?) do
    for cells <- rows do
      row = element("TR")

      for cell <- cells do
        element =
          case header? do
            true -> element("TH")
            :group -> element("TH", {:group, cell.colspan})
            false -> element("TD", {cell.rowspan, cell.colspan})
          end

        %{cell | style: Map.put(cell.style, :structure, [element, row | table])}
      end
    end
  end

  def figure(doc, opts, draw) do
    unless Keyword.keyword?(opts), do: raise(ArgumentError, "expected keyword options")
    {alts, opts} = Keyword.split(opts, [:alt])

    path =
      case alts do
        [] ->
          nil

        [alt: ""] ->
          nil

        [alt: alt] when is_binary(alt) and byte_size(alt) <= 8192 ->
          unless String.valid?(alt) and String.trim(alt) != "" and
                   not String.contains?(alt, "\0"),
                 do: invalid_alt!()

          if doc.tagged, do: [element("Figure", alt)]

        _ ->
          invalid_alt!()
      end

    mark(doc, path, &draw.(&1, opts))
  end

  defp invalid_alt!,
    do:
      raise(ArgumentError, "alt must be a UTF-8 description up to 8192 bytes or an empty string")

  # Capture one complete line or figure as a single operation.
  # Its final page and MCID are unknown until detached layouts are placed.
  def mark(%{tagged: false} = doc, _, draw), do: draw.(doc)

  def mark(doc, path, draw) do
    drawn = draw.(%{doc | tagged: false, ops: []})
    commands = Enum.reverse(drawn.ops)
    op = if path, do: {:marked, path, commands}, else: artifact(true, commands)
    %{drawn | tagged: true, ops: [op | doc.ops]}
  end

  def artifact(false, commands), do: commands
  def artifact(true, []), do: []
  def artifact(true, commands), do: ["/Artifact BMC\n", commands, "EMC\n"]

  def page(false, ops), do: {Enum.reverse(ops), []}

  def page(true, ops) do
    {commands, {_, paths}} =
      Enum.map_reduce(Enum.reverse(ops), {0, []}, fn
        {:marked, [{_, role, _} | _] = path, commands}, {mcid, paths} ->
          marked = [
            "/",
            role,
            " << /MCID ",
            Integer.to_string(mcid),
            " >> BDC\n",
            commands,
            "EMC\n"
          ]

          {marked, {mcid + 1, [path | paths]}}

        command, state ->
          {command, state}
      end)

    {commands, Enum.reverse(paths)}
  end
end
