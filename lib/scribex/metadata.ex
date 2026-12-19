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
        part = if doc.pdfa == :a3b, do: 3, else: 2

        {"pdfaid", "http://www.aiim.org/pdfa/ns/id/",
         "<pdfaid:part>#{part}</pdfaid:part><pdfaid:conformance>B</pdfaid:conformance>"}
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
      #{extension(doc.attachments)}</rdf:RDF>
    </x:xmpmeta>
    <?xpacket end="w"?>
    """
  end

  # Only an explicitly designated attachment declares the invoice profile.
  defp extension(%{"factur-x.xml" => %{association: %{factur_x: :minimum}}}), do: factur_x()
  defp extension(_), do: ""

  @fx_namespace "urn:factur-x:pdfa:CrossIndustryDocument:invoice:1p0#"
  @fx_properties [
    {"DocumentType", "INVOICE", "Document type"},
    {"DocumentFileName", "factur-x.xml", "Embedded invoice filename"},
    {"Version", "1.0", "Factur-X XML schema version"},
    {"ConformanceLevel", "MINIMUM", "Invoice data profile"}
  ]

  defp factur_x do
    fields = for {name, value, _} <- @fx_properties, do: "<fx:#{name}>#{value}</fx:#{name}>"

    properties =
      for {name, _, description} <- @fx_properties do
        """
        <rdf:li rdf:parseType="Resource">
          <pdfaProperty:name>#{name}</pdfaProperty:name>
          <pdfaProperty:valueType>Text</pdfaProperty:valueType>
          <pdfaProperty:category>external</pdfaProperty:category>
          <pdfaProperty:description>#{description}</pdfaProperty:description>
        </rdf:li>
        """
      end

    """
    <rdf:Description rdf:about="" xmlns:fx="#{@fx_namespace}">
      #{fields}
    </rdf:Description>
    <rdf:Description rdf:about=""
        xmlns:pdfaExtension="http://www.aiim.org/pdfa/ns/extension/"
        xmlns:pdfaSchema="http://www.aiim.org/pdfa/ns/schema#"
        xmlns:pdfaProperty="http://www.aiim.org/pdfa/ns/property#">
      <pdfaExtension:schemas>
        <rdf:Bag>
          <rdf:li rdf:parseType="Resource">
            <pdfaSchema:schema>Factur-X PDFA Extension Schema</pdfaSchema:schema>
            <pdfaSchema:namespaceURI>#{@fx_namespace}</pdfaSchema:namespaceURI>
            <pdfaSchema:prefix>fx</pdfaSchema:prefix>
            <pdfaSchema:property><rdf:Seq>#{properties}</rdf:Seq></pdfaSchema:property>
          </rdf:li>
        </rdf:Bag>
      </pdfaExtension:schemas>
    </rdf:Description>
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
