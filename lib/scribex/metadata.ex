defmodule Scribex.Metadata do
  @moduledoc false

  def validate!(opts, profile) do
    for key <- [:title, :author] do
      text = opts[key]
      if opts[:pdfa], do: Scribex.PDFA.check_string!(text, key)

      if Regex.match?(~r/[\x00-\x08\x0B\x0C\x0E-\x1F\x{FFFE}\x{FFFF}]/u, text),
        do: raise(ArgumentError, "#{profile} #{key} contains invalid XML characters")
    end

    :ok
  end

  def xmp(doc) do
    {prefix, namespace, identification} =
      if doc.pdfa do
        {"pdfaid", "http://www.aiim.org/pdfa/ns/id/",
         "<pdfaid:part>2</pdfaid:part><pdfaid:conformance>B</pdfaid:conformance>"}
      else
        {"pdfuaid", "http://www.aiim.org/pdfua/ns/id/", "<pdfuaid:part>1</pdfuaid:part>"}
      end

    """
    <?xpacket begin="\uFEFF" id="W5M0MpCehiHzreSzNTczkc9d"?>
    <x:xmpmeta xmlns:x="adobe:ns:meta/">
      <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:#{prefix}="#{namespace}"
            xmlns:dc="http://purl.org/dc/elements/1.1/">
          #{identification}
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
end
