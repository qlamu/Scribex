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

  def validate_profile!(false, _), do: :ok

  def validate_profile!(:ua1, opts) do
    if opts[:pdfa], do: raise(ArgumentError, "cannot combine pdfua and pdfa")
    unless opts[:tagged], do: raise(ArgumentError, "PDF/UA requires tagging")
    unless opts[:lang], do: raise(ArgumentError, "PDF/UA requires lang")

    if String.trim(opts[:title]) == "",
      do: raise(ArgumentError, "PDF/UA requires a nonblank title")

    Scribex.Metadata.validate!(opts, "PDF/UA")
  end

  def validate_profile!(_, _), do: raise(ArgumentError, "pdfua must be false or :ua1")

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

  # Keep a single identity across wrapping, font fallback and page breaks.
  def link(%{tagged: true}, target, text) do
    label =
      if byte_size(text) <= 8192 and String.trim(text) != "" do
        String.replace(text, ~r/\s+/u, " ")
      else
        if is_binary(target), do: target, else: Scribex.Navigation.name(target)
      end

    %{target: target, element: element("Link", label)}
  end

  def link(_, target, _), do: target

  def link_path(%{element: link}, parent), do: [link | parent || []]
  def link_path(_, parent), do: parent

  def annotation(doc, %{type: :radio} = group) do
    choices =
      for {value, label} <- group.choices do
        annotation(doc, %{value: value, label: group.label <> " — " <> label})
      end

    %{group | choices: choices}
  end

  def annotation(%{tagged: false}, item), do: item

  def annotation(_, %{type: :note} = note),
    do: Map.put(note, :structure, [element("Annot", note.contents)])

  def annotation(_, field), do: Map.put(field, :structure, [element("Form", field.label)])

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
