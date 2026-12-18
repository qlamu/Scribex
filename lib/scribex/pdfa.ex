defmodule Scribex.PDFA do
  @moduledoc false

  # Compact ICC Profiles by Clinton Ingram, CC0 1.0.
  # https://github.com/saucecontrol/Compact-ICC-Profiles
  @external_resource Path.expand("../../assets/sRGB-v2-magic.icc", __DIR__)
  @srgb File.read!(@external_resource)
  def profile, do: @srgb

  def validate!(false, _), do: :ok

  def validate!(:a2b, opts) do
    for key <- [:title, :author] do
      text = opts[key]
      check_string!(text, key)

      if Regex.match?(~r/[\x00-\x08\x0B\x0C\x0E-\x1F\x{FFFE}\x{FFFF}]/u, text),
        do: raise(ArgumentError, "PDF/A #{key} contains invalid XML characters")
    end

    :ok
  end

  def validate!(_, _), do: raise(ArgumentError, "pdfa must be false or :a2b")

  # PDF/A-2 limits string objects to 32,767 bytes, including the UTF-16 BOM.
  def check_string!(text, label) when byte_size(text) > 16_382 do
    # A single UTF-16 code unit can take up to three bytes in UTF-8.
    if byte_size(text) > 3 * 16_382 or
         byte_size(:unicode.characters_to_binary(text, :utf8, {:utf16, :big})) > 32_765,
       do: raise(ArgumentError, "PDF/A #{label} exceeds 32767 bytes in UTF-16 with BOM")
  end

  def check_string!(_, _), do: :ok

  # Scribex writes each graphics save at the start of an operation and
  # restores either at its end or with a separate Q after a scoped callback.
  # Walk the final iodata, including tag wrappers and layout translations,
  # without copying the stream or descending into paths and text runs.
  def check_commands!(false, _), do: :ok

  def check_commands!(:a2b, commands) do
    0 = depth(commands, 0)
    :ok
  end

  defp depth(["q " <> _ | _], 28),
    do: raise(ArgumentError, "PDF/A graphics state nesting exceeds 28 levels")

  defp depth(["q " <> _ | _] = op, level) do
    case List.last(op) do
      tail when is_binary(tail) -> if String.ends_with?(tail, "Q\n"), do: level, else: level + 1
      _ -> level + 1
    end
  end

  defp depth("Q\n", level), do: level - 1
  defp depth(ops, level) when is_list(ops), do: Enum.reduce(ops, level, &depth/2)
  defp depth(_, level), do: level

  def xmp(doc) do
    """
    <?xpacket begin="\uFEFF" id="W5M0MpCehiHzreSzNTczkc9d"?>
    <x:xmpmeta xmlns:x="adobe:ns:meta/">
      <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/"
            xmlns:dc="http://purl.org/dc/elements/1.1/">
          <pdfaid:part>2</pdfaid:part>
          <pdfaid:conformance>B</pdfaid:conformance>
          <dc:format>application/pdf</dc:format>
          <dc:title><rdf:Alt><rdf:li xml:lang="x-default">#{escape(doc.title)}</rdf:li></rdf:Alt></dc:title>
          <dc:creator><rdf:Seq><rdf:li>#{escape(doc.author)}</rdf:li></rdf:Seq></dc:creator>
        </rdf:Description>
      </rdf:RDF>
    </x:xmpmeta>
    <?xpacket end="w"?>
    """
  end

  defp escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\r", "&#13;")
  end

  # Hash serialized objects incrementally so streaming never rereads a page.
  # The two identifiers match because Scribex always writes a new file.
  def digest(false), do: nil
  def digest(:a2b), do: :erlang.md5_init()

  def update(nil, _), do: nil
  def update(state, data), do: :erlang.md5_update(state, data)

  def trailer(nil), do: []

  def trailer(state) do
    id = state |> :erlang.md5_final() |> Base.encode16()
    [" /ID [<", id, "> <", id, ">]"]
  end
end
