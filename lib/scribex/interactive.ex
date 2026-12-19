defmodule Scribex.Interactive do
  @moduledoc false
  alias Scribex.{Font, Tagging}

  @max_bytes 32 * 1024 * 1024

  def text_field(doc, x, y, name, opts) do
    opts = options!(opts, [:label, width: 180, height: 24, size: 11, value: ""])
    size = points!(opts[:size], :size)
    width = points!(opts[:width], :width)
    height = points!(opts[:height], :height)

    if width <= 8 or height < size * 1.2 + 4,
      do: raise(ArgumentError, "text field needs width > 8 and height >= 1.2 * size + 4")

    value = text!(opts[:value], "field value", 4096) |> String.normalize(:nfc)
    bytes = field_bytes(doc, value)
    field = %{type: :text, value: value, bytes: bytes, size: size}
    annotate(doc, x, y, width, height, field!(doc, field, name, opts))
  end

  defp field_bytes(%{pdfua: :ua1, form_font: :helvetica}, _),
    do: raise(ArgumentError, "PDF/UA text fields require a registered TrueType :form_font")

  defp field_bytes(doc, value) do
    # Keep the existing single-line WinAnsi input contract for both encodings.
    glyphs = Font.glyphs(value, %{font: :helvetica, fallback: [], scale: 1})

    case Font.lookup!(doc, doc.form_font) do
      :helvetica ->
        {bytes, _} = Font.encode(glyphs, :helvetica, %{})
        bytes

      %{field_encoding: encoding} ->
        for {cp, _, _} <- glyphs, into: <<>> do
          {cid, _, _} = Map.get(encoding, cp) || Font.missing!(cp)
          <<cid::16>>
        end
    end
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
