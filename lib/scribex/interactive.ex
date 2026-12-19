defmodule Scribex.Interactive do
  @moduledoc false
  alias Scribex.{Font, Layout, Tagging}

  @max_bytes 32 * 1024 * 1024

  def text_field(doc, x, y, name, opts) do
    opts = options!(opts, [:label, :height, width: 180, size: 11, value: "", multiline: false])
    multiline = opts[:multiline]
    unless is_boolean(multiline), do: raise(ArgumentError, "multiline must be boolean")
    value = text!(opts[:value], "field value", 4096) |> String.normalize(:nfc)
    value = if multiline, do: String.replace(value, ["\r\n", "\r"], "\n"), else: value
    field = %{type: :text, value: value, multiline: multiline}
    variable_field(doc, x, y, name, field, opts)
  end

  def select_field(doc, x, y, name, choices, opts) do
    opts = options!(opts, [:label, :value, width: 180, height: 24, size: 11])
    choices = choices!(choices, 1, 256, &choice!/1)
    value = choice!(Keyword.get(opts, :value, hd(choices)))
    unless value in choices, do: raise(ArgumentError, "select value must be one of the choices")

    field = %{type: :select, value: value, choices: choices, multiline: false}
    variable_field(doc, x, y, name, field, opts)
  end

  defp choice!(text) do
    text = text!(text, "select choice", 1024) |> String.normalize(:nfc)
    if String.trim(text) == "", do: raise(ArgumentError, "select choices must be nonblank")
    text
  end

  defp variable_field(doc, x, y, name, field, opts) do
    size = points!(opts[:size], :size)
    width = points!(opts[:width], :width)
    height = points!(Keyword.get(opts, :height, if(field.multiline, do: 64, else: 24)), :height)

    if width <= 8 or height < size * 1.2 + 4,
      do: raise(ArgumentError, "field needs width > 8 and height >= 1.2 * size + 4")

    if doc.pdfua == :ua1 and doc.form_font == :helvetica,
      do:
        raise(
          ArgumentError,
          "PDF/UA text and select fields require a registered TrueType :form_font"
        )

    face = Font.lookup!(doc, doc.form_font)
    lines = field_lines(field, face, width, size)
    field = Map.merge(field, %{lines: lines, size: size})
    annotate(doc, x, y, width, height, field!(doc, field, name, opts))
  end

  defp field_lines(%{multiline: true, value: value}, face, width, size) do
    value
    |> String.split("\n")
    |> Enum.flat_map(fn line ->
      line |> field_glyphs(face) |> Layout.wrap_glyphs((width - 8) * 1000 / size)
    end)
    |> Enum.map(&encode_line(&1, face))
  end

  defp field_lines(field, face, _, _) do
    # Readers can later display any of the options using this font.
    Enum.each(Map.get(field, :choices, []), fn choice ->
      if choice != field.value, do: field_glyphs(choice, face)
    end)

    [encode_line(field_glyphs(field.value, face), face)]
  end

  defp field_glyphs(value, face) do
    style = %{font: :helvetica, fallback: [], scale: 1, spacing: 0, kerning: false}
    glyphs = Font.glyphs(value, style)

    case face do
      :helvetica ->
        glyphs

      %{field_encoding: encoding} ->
        for {cp, _, _} <- glyphs do
          {cid, _, width} = Map.get(encoding, cp) || Font.missing!(cp)
          {cp, {style, cid, width}, width}
        end
    end
  end

  defp encode_line(glyphs, :helvetica), do: elem(Font.encode(glyphs, :helvetica, %{}), 0)
  defp encode_line(glyphs, _), do: for({_, {_, cid, _}, _} <- glyphs, into: <<>>, do: <<cid::16>>)

  def radio_group(doc, x, y, name, choices, opts) do
    opts = options!(opts, [:label, :value, :spacing, size: 16])
    size = points!(opts[:size], :size)
    spacing = points!(Keyword.get(opts, :spacing, min(size + 8, 14_400)), :spacing)
    if spacing < size, do: raise(ArgumentError, "radio spacing must be at least the button size")
    choices = choices!(choices, 2, 64, &radio_choice!/1)
    keys = Enum.map(choices, &elem(&1, 0))

    if "Off" in keys or Enum.uniq(keys) != keys,
      do: raise(ArgumentError, "radio values must be unique and cannot be Off")

    if Enum.uniq_by(choices, &elem(&1, 1)) != choices,
      do: raise(ArgumentError, "radio labels must be unique")

    value = Keyword.get(opts, :value, "Off")

    if Keyword.has_key?(opts, :value) and value not in keys,
      do: raise(ArgumentError, "radio value must be one of the choices")

    group = %{type: :radio, choices: choices, spacing: spacing, value: value}

    annotate(
      doc,
      x,
      y,
      size,
      size + (length(choices) - 1) * spacing,
      field!(doc, group, name, opts)
    )
  end

  defp radio_choice!({key, label}) do
    label = text!(label, "radio label", 1024) |> String.normalize(:nfc)
    if String.trim(label) == "", do: raise(ArgumentError, "radio labels must be nonblank")

    unless is_binary(key) and byte_size(key) in 1..127 and
             Regex.match?(~r/\A[A-Za-z0-9_-]+\z/, key),
           do: raise(ArgumentError, "expected a simple ASCII radio value up to 127 bytes")

    {key, label}
  end

  defp radio_choice!(key) when is_binary(key), do: radio_choice!({key, key})
  defp radio_choice!(_), do: raise(ArgumentError, "expected a radio value or {value, label}")

  defp choices!(choices, min, max, validate) do
    unless is_list(choices) and length(choices) in min..max,
      do: raise(ArgumentError, "expected a list of #{min} to #{max} choices")

    choices = Enum.map(choices, validate)
    if Enum.uniq(choices) != choices, do: raise(ArgumentError, "choices must be unique")
    choices
  end

  def checkbox(doc, x, y, name, opts) do
    opts = options!(opts, [:label, size: 16, checked: false])
    size = points!(opts[:size], :size)
    unless is_boolean(opts[:checked]), do: raise(ArgumentError, "checked must be boolean")
    field = %{type: :checkbox, checked: opts[:checked]}
    annotate(doc, x, y, size, size, field!(doc, field, name, opts))
  end

  defp field!(doc, field, name, opts) do
    name = text!(name, "field name", 255)

    if String.trim(name) == "" or String.contains?(name, "."),
      do: raise(ArgumentError, "field names must be nonblank and cannot contain periods")

    label = text!(Keyword.get(opts, :label, name), "field label", 1024)

    label =
      cond do
        not doc.tagged or String.trim(label) != "" -> label
        doc.pdfua -> raise ArgumentError, "PDF/UA field label must be nonblank"
        true -> name
      end

    Map.merge(field, %{name: name, label: label})
  end

  def note(doc, x, y, contents, opts) do
    opts = options!(opts, title: "")
    title = text!(opts[:title], "note title", 1024)
    contents = text!(contents, "note contents", 8192)

    if String.trim(contents) == "", do: raise(ArgumentError, "note contents must be nonblank")
    annotate(doc, x, y, 18, 18, %{type: :note, title: title, contents: contents})
  end

  # Page annotations share the placement and pagination path used by links.
  defp annotate(%{pdfa: profile}, _, _, _, _, _) when profile in [:a2b, :a3b],
    do: raise(ArgumentError, "Scribex PDF/A output does not support form fields or notes")

  defp annotate(doc, x, y, width, height, item) do
    unless is_number(x) and is_number(y) and abs(x) <= 1_000_000 and abs(y) <= 1_000_000,
      do: raise(ArgumentError, "annotation coordinates must be within ±1000000 points")

    top = doc.height - y
    rect = [x, top - height, x + width, top]

    item = Tagging.annotation(doc, item)
    %{doc | links: [{item, rect} | doc.links]}
  end

  def attach_file(%{pdfa: :a2b}, _, _, _),
    do:
      raise(
        ArgumentError,
        "Scribex PDF/A-2b does not support attachments. Use pdfa: :a3b for associated files"
      )

  def attach_file(doc, name, data, opts) do
    allowed =
      if doc.pdfa == :a3b,
        do: [:mime_type, :relationship, :modified_at, :factur_x],
        else: [:mime_type]

    opts = options!(opts, allowed)

    unless is_binary(name) and byte_size(name) in 1..255 and
             Regex.match?(~r/\A[A-Za-z0-9_-][A-Za-z0-9_. -]*\z/, name) and
             not String.ends_with?(name, [" ", "."]),
           do: raise(ArgumentError, "expected a simple ASCII attachment filename up to 255 bytes")

    if Map.has_key?(doc.attachments, name),
      do: raise(ArgumentError, "duplicate attachment #{inspect(name)}")

    unless is_binary(data) and byte_size(data) + doc.attachment_bytes <= @max_bytes and
             map_size(doc.attachments) < 256,
           do:
             raise(
               ArgumentError,
               "expected binary attachments totaling at most 32 MiB and 256 files"
             )

    mime =
      Keyword.get(
        opts,
        :mime_type,
        if(doc.pdfa == :a3b, do: nil, else: "application/octet-stream")
      )

    unless is_binary(mime) and byte_size(mime) <= 126 and
             Regex.match?(~r/\A[a-zA-Z0-9.+_-]+\/[a-zA-Z0-9.+_-]+\z/, mime),
           do: raise(ArgumentError, "expected :mime_type such as text/plain")

    file = %{mime: mime, data: data, association: association(doc.pdfa, name, mime, data, opts)}

    %{
      doc
      | attachments: Map.put(doc.attachments, name, file),
        attachment_bytes: doc.attachment_bytes + byte_size(data)
    }
  end

  @relationships %{
    source: "Source",
    data: "Data",
    alternative: "Alternative",
    supplement: "Supplement",
    unspecified: "Unspecified"
  }

  defp association(false, _, _, _, _), do: nil

  defp association(:a3b, name, mime, data, opts) do
    relationship =
      @relationships[opts[:relationship]] ||
        raise(
          ArgumentError,
          "PDF/A-3b requires :relationship of :source, :data, :alternative, :supplement or :unspecified"
        )

    factur_x = Keyword.get(opts, :factur_x, false)

    if factur_x != false and
         not (factur_x == :minimum and name == "factur-x.xml" and mime == "text/xml" and
                relationship == "Data" and data != ""),
       do:
         raise(
           ArgumentError,
           "factur_x: :minimum requires nonempty factur-x.xml with MIME type text/xml and relationship: :data"
         )

    %{
      relationship: relationship,
      modified_at: modified_at(opts[:modified_at]),
      factur_x: factur_x
    }
  end

  defp modified_at(nil), do: nil

  defp modified_at(
         %DateTime{calendar: Calendar.ISO, utc_offset: 0, std_offset: 0, year: year} = date
       )
       when year in 1..9999 do
    Calendar.strftime(date, "D:%Y%m%d%H%M%SZ")
  end

  defp modified_at(_), do: raise(ArgumentError, "expected :modified_at to be a UTC DateTime")

  defp options!(opts, allowed) do
    unless Keyword.keyword?(opts) and length(opts) == map_size(Map.new(opts)),
      do: raise(ArgumentError, "expected a keyword list with unique keys")

    Keyword.validate!(opts, allowed)
  end

  defp points!(n, _) when is_number(n) and n >= 1 and n <= 14_400, do: n
  defp points!(_, key), do: raise(ArgumentError, "#{key} must be between 1 and 14400 points")

  defp text!(text, label, limit) do
    unless is_binary(text) and byte_size(text) <= limit and String.valid?(text) and
             not String.contains?(text, "\0"),
           do: raise(ArgumentError, "#{label} must be UTF-8 up to #{limit} bytes without NUL")

    text
  end
end
