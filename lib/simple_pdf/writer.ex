defmodule SimplePDF.Writer do
  @moduledoc false
  alias SimplePDF.{Font, Layout}

  @header <<"%PDF-1.4\n%", 226, 227, 207, 211, "\n">>

  def document(doc) do
    {pages, used} = pages(doc)

    {resources, objects} =
      used
      |> Enum.sort_by(fn {_, {tag, _}} -> tag end)
      |> Enum.map_reduce({4, []}, fn {key, {tag, used}}, objects ->
        {id, objects} = font(Font.lookup!(doc, key), used, doc.compress, objects)
        {["/", tag, " ", ref(id), " "], objects}
      end)

    {images, objects} =
      doc.images
      |> Enum.sort_by(fn {_, image} -> image.tag end)
      |> Enum.map_reduce(objects, fn {data, image}, objects ->
        dict = [
          " /Type /XObject /Subtype /Image /Width ",
          int(image.width),
          " /Height ",
          int(image.height),
          " /ColorSpace /",
          image.space,
          " /BitsPerComponent 8 /Filter /DCTDecode"
        ]

        {id, objects} = add(objects, stream(data, false, dict))
        {["/", image.tag, " ", ref(id), " "], objects}
      end)

    {kids, {next, reversed}} =
      pages
      |> Enum.map_reduce(objects, fn ops, objects ->
        {stream_id, objects} = add(objects, stream(Enum.reverse(ops), doc.compress))

        {page_id, objects} =
          add(objects, ["<< /Type /Page /Parent 2 0 R /Contents ", ref(stream_id), " >>"])

        {[ref(page_id), " "], objects}
      end)

    tree = [
      "<< /Type /Pages /Count ",
      int(length(kids)),
      " /Kids [",
      kids,
      "] /MediaBox [0 0 ",
      Layout.number(doc.width),
      " ",
      Layout.number(doc.height),
      "] /Resources << /Font << ",
      resources,
      " >> /XObject << ",
      images,
      " >> >> >>"
    ]

    metadata =
      Enum.map([Title: doc.title, Author: doc.author], fn {key, value} ->
        ["/", Atom.to_string(key), " <", utf16_hex(value, true), "> "]
      end)

    objects = [
      "<< /Type /Catalog /Pages 2 0 R >>",
      tree,
      ["<< ", metadata, " >>"] | Enum.reverse(reversed)
    ]

    serialize(objects, next)
  end

  defp pages(doc) do
    pages = Enum.reverse([doc.ops | doc.finished])

    if doc.page_numbers do
      total = length(pages)
      style = Layout.style(doc, font: :helvetica, size: 9, align: :right, color: "#526473")

      pages
      |> Enum.with_index(1)
      |> Enum.map_reduce(doc.used, fn {ops, index}, used ->
        glyphs = Font.glyphs("#{index} / #{total}", style.font)

        page =
          Layout.draw(
            %{doc | ops: ops, used: used},
            glyphs,
            style,
            doc.width - doc.left,
            doc.height - doc.top / 2 + 3,
            0
          )

        {page.ops, page.used}
      end)
    else
      {pages, doc.used}
    end
  end

  defp font(name, _, _, objects) when is_atom(name) do
    add(objects, [
      "<< /Type /Font /Subtype /Type1 /BaseFont /",
      Font.base_name(name),
      " /Encoding /WinAnsiEncoding >>"
    ])
  end

  defp font(font, used, compress, objects) do
    entries = Enum.sort_by(used, fn {_, {cid, _, _}} -> cid end)

    {file, objects} =
      add(objects, stream(font.data, compress, [" /Length1 ", int(byte_size(font.data))]))

    {descriptor, objects} =
      add(objects, [
        "<< /Type /FontDescriptor /FontName /",
        font.name,
        " /Flags ",
        int(font.flags),
        " /FontBBox [",
        Enum.join(font.box, " "),
        "] /ItalicAngle ",
        Layout.number(font.angle),
        " /Ascent ",
        int(font.ascent),
        " /Descent ",
        int(font.descent),
        " /CapHeight ",
        int(font.cap),
        " /StemV 80 /FontFile2 ",
        ref(file),
        " >>"
      ])

    gids = [<<0, 0>> | Enum.map(entries, fn {_, {_, gid, _}} -> <<gid::16>> end)]
    {mapping, objects} = add(objects, stream(gids, compress))
    widths = Enum.map(entries, fn {_, {_, _, w}} -> [int(w), " "] end)

    {descendant, objects} =
      add(objects, [
        "<< /Type /Font /Subtype /CIDFontType2 /BaseFont /",
        font.name,
        " /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor ",
        ref(descriptor),
        " /W [1 [",
        widths,
        "]] /CIDToGIDMap ",
        ref(mapping),
        " >>"
      ])

    {unicode, objects} = add(objects, stream(to_unicode(entries), compress))

    add(objects, [
      "<< /Type /Font /Subtype /Type0 /BaseFont /",
      font.name,
      " /Encoding /Identity-H /DescendantFonts [",
      ref(descendant),
      "] /ToUnicode ",
      ref(unicode),
      " >>"
    ])
  end

  defp to_unicode(entries) do
    blocks =
      Enum.map(Enum.chunk_every(entries, 100), fn group ->
        pairs =
          Enum.map(group, fn {cp, {cid, _, _}} ->
            ["<", Base.encode16(<<cid::16>>), "> <", utf16_hex(<<cp::utf8>>, false), ">\n"]
          end)

        [int(length(group)), " beginbfchar\n", pairs, "endbfchar\n"]
      end)

    [
      "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n",
      "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n",
      "/CMapName /SimplePDF-UCS def\n/CMapType 2 def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n",
      blocks,
      "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n"
    ]
  end

  defp utf16_hex(text, bom) do
    bytes = :unicode.characters_to_binary(text, :utf8, {:utf16, :big})
    [if(bom, do: "FEFF", else: ""), Base.encode16(bytes)]
  end

  defp ref(id), do: [int(id), " 0 R"]
  defp int(n), do: Integer.to_string(n)
  defp add({id, objects}, obj), do: {id, {id + 1, [obj | objects]}}

  defp stream(data, compress, extra \\ []) do
    data = if compress, do: :zlib.compress(data), else: data

    [
      "<< /Length ",
      int(IO.iodata_length(data)),
      extra,
      if(compress, do: " /Filter /FlateDecode", else: ""),
      " >>\nstream\n",
      data,
      "\nendstream"
    ]
  end

  defp serialize(objects, count) do
    {entries, xref_offset} =
      objects
      |> Enum.with_index(1)
      |> Enum.map_reduce(byte_size(@header), fn {data, id}, offset ->
        obj = [int(id), " 0 obj\n", data, "\nendobj\n"]

        {{obj, [String.pad_leading(int(offset), 10, "0"), " 00000 n \n"]},
         offset + IO.iodata_length(obj)}
      end)

    {body, offsets} = Enum.unzip(entries)

    [
      @header,
      body,
      "xref\n0 ",
      int(count),
      "\n0000000000 65535 f \n",
      offsets,
      "trailer\n<< /Size ",
      int(count),
      " /Root 1 0 R /Info 3 0 R >>\nstartxref\n",
      int(xref_offset),
      "\n%%EOF\n"
    ]
  end
end
