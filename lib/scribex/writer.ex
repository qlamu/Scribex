defmodule Scribex.Writer do
  @moduledoc false
  alias Scribex.{Font, Layout, Navigation}

  @header <<"%PDF-1.4\n%", 226, 227, 207, 211, "\n">>

  def document(doc) do
    {doc, contents, navigation} = Navigation.prepare(doc)
    {pages, used} = pages(doc, contents)

    {resources, objects} = resources(doc, used, {4, []})

    {kids, objects} =
      pages
      |> Enum.map_reduce(objects, fn {commands, links}, objects ->
        {stream_id, objects} = add(objects, stream(commands, doc.compress))

        {annots, objects} = annotations(links, objects)
        {page_id, objects} = add(objects, page_object(ref(stream_id), annots))

        {page_id, objects}
      end)

    {roots, {_next, reversed}} = roots(doc, kids, resources, navigation, objects)
    [@header, serialize_tail(roots, Enum.reverse(reversed), [], byte_size(@header))]
  end

  defp draw_regions(doc, used) do
    # Render once, after body fonts and images have their resource names.
    # The detached page lets a callback draw without touching the streaming file.
    page = %{doc | used: used, ops: [], finished: [], output: nil}

    [{"PageHeader", doc.top, doc.header}, {"PageFooter", Layout.body_bottom(doc), doc.footer}]
    |> Enum.reject(fn {_, _, {_, draw}} -> is_nil(draw) end)
    |> Enum.map_reduce(page, fn {name, y, {height, draw}}, page ->
      drawn = Layout.draw_positioned(%{page | cursor: y, ops: []}, y, draw, name)
      box = [doc.left, doc.height - y - height, doc.width - doc.left, doc.height - y]
      {{name, box, Enum.reverse(drawn.ops)}, drawn}
    end)
  end

  defp resources(doc, used, objects) do
    {regions, doc} = draw_regions(doc, used)

    {fonts, objects} =
      doc.used
      |> Enum.sort_by(fn {_, {tag, _}} -> tag end)
      |> Enum.map_reduce(objects, fn {key, {tag, used}}, objects ->
        {id, objects} = font(Font.lookup!(doc, key), used, doc.compress, objects)
        {["/", tag, " ", ref(id), " "], objects}
      end)

    {images, objects} =
      doc.images
      |> Enum.sort_by(fn {_, image} -> image.tag end)
      |> Enum.map_reduce(objects, fn {_, image}, objects ->
        {mask, objects} =
          if image.mask do
            {id, objects} = add(objects, image_stream(image, "/DeviceGray", image.mask, []))
            {[" /SMask ", ref(id)], objects}
          else
            {[], objects}
          end

        {id, objects} = add(objects, image_stream(image, image.space, image.data, mask))
        {["/", image.tag, " ", ref(id), " "], objects}
      end)

    {states, objects} = graphics_resources(doc.opacities, "ExtGState", objects, &opacity/1)
    {shadings, objects} = graphics_resources(doc.shadings, "Shading", objects, &shading/1)
    shared = [" /Resources << /Font << ", fonts, " >>", states, shadings, " /XObject << ", images]

    # A component can reference earlier components. Give each form only the
    # component names it actually uses, keeping the resource graph acyclic.
    components = doc.components |> Map.values() |> Enum.sort_by(& &1.tag)

    refs =
      components
      |> Enum.with_index(elem(objects, 0))
      |> Map.new(fn {form, id} -> {form.tag, ["/", form.tag, " ", ref(id), " "]} end)

    objects =
      Enum.reduce(components, objects, fn form, objects ->
        dependencies = Enum.map(form.dependencies, &Map.fetch!(refs, &1))
        box = [0, 0, form.width, form.height]

        {_, objects} =
          add(objects, form_stream(form.commands, box, [shared, dependencies], doc.compress))

        objects
      end)

    shared = [shared, Enum.map(components, &Map.fetch!(refs, &1.tag))]

    {forms, objects} =
      Enum.map_reduce(regions, objects, fn {name, box, commands}, objects ->
        {id, objects} = add(objects, form_stream(commands, box, shared, doc.compress))
        {["/", name, " ", ref(id), " "], objects}
      end)

    {[shared, forms, " >> >>"], objects}
  end

  defp form_stream(commands, box, resources, compress) do
    dict = [
      " /Type /XObject /Subtype /Form /BBox [",
      Enum.map_join(box, " ", &Layout.number/1),
      "]",
      resources,
      " >> >>"
    ]

    stream(commands, compress, dict)
  end

  defp graphics_resources(entries, _, objects, _) when map_size(entries) == 0, do: {[], objects}

  defp graphics_resources(entries, type, objects, encode) do
    {refs, objects} =
      entries
      |> Enum.sort_by(&elem(&1, 1))
      |> Enum.map_reduce(objects, fn {key, tag}, objects ->
        {id, objects} = add(objects, encode.(key))
        {["/", tag, " ", ref(id), " "], objects}
      end)

    {[" /", type, " << ", refs, " >>"], objects}
  end

  defp opacity({fill, stroke}) do
    ["<< /Type /ExtGState /ca ", Layout.number(fill), " /CA ", Layout.number(stroke), " >>"]
  end

  defp shading({type, coords, colors}) do
    [
      "<< /ShadingType ",
      int(type),
      " /ColorSpace /DeviceRGB /Coords [",
      coords,
      "] /Extend [true true] /Function ",
      gradient(colors),
      " >>"
    ]
  end

  defp gradient([from, to]) do
    ["<< /FunctionType 2 /Domain [0 1] /C0 [", from, "] /C1 [", to, "] /N 1 >>"]
  end

  defp gradient(colors) do
    intervals = length(colors) - 1
    functions = colors |> Enum.chunk_every(2, 1, :discard) |> Enum.map(&gradient/1)
    bounds = Enum.map_join(1..(intervals - 1), " ", &Layout.number(&1 / intervals))

    [
      "<< /FunctionType 3 /Domain [0 1] /Functions [",
      functions,
      "] /Bounds [",
      bounds,
      "] /Encode [",
      List.duplicate("0 1 ", intervals),
      "] >>"
    ]
  end

  defp image_stream(image, space, data, mask) do
    dict = [
      " /Type /XObject /Subtype /Image /Width ",
      int(image.width),
      " /Height ",
      int(image.height),
      " /ColorSpace ",
      space,
      " /BitsPerComponent 8 /Filter ",
      image.filter,
      mask
    ]

    stream(data, false, dict)
  end

  defp page_object(contents, annots),
    do: ["<< /Type /Page /Parent 2 0 R /Contents ", contents, annots, " >>"]

  defp annotations([], objects), do: {[], objects}

  defp annotations(links, objects) do
    {refs, objects} =
      Enum.map_reduce(Enum.reverse(links), objects, fn {target, rect}, acc ->
        annotation = [
          "<< /Type /Annot /Subtype /Link /Rect [",
          Enum.map_join(rect, " ", &Layout.number/1),
          "] /Border [0 0 0] ",
          link_action(target),
          " >>"
        ]

        {id, acc} = add(acc, annotation)
        {[ref(id), " "], acc}
      end)

    {[" /Annots [", refs, "]"], objects}
  end

  defp link_action(uri) when is_binary(uri),
    do: ["/A << /S /URI /URI <", Base.encode16(uri), "> >>"]

  defp link_action(target), do: ["/Dest <", utf16_hex(Navigation.name(target), true), ">"]

  defp roots(doc, kids, resources, navigation, objects) do
    tree = [
      "<< /Type /Pages /Count ",
      int(length(kids)),
      " /Kids [",
      Enum.map(kids, &[ref(&1), " "]),
      "] /MediaBox [0 0 ",
      Layout.number(doc.width),
      " ",
      Layout.number(doc.height),
      "]",
      resources,
      " >>"
    ]

    metadata =
      Enum.map([Title: doc.title, Author: doc.author], fn {key, value} ->
        ["/", Atom.to_string(key), " <", utf16_hex(value, true), "> "]
      end)

    pages = List.to_tuple(kids)
    names = destination_names(navigation.names, pages)
    {outlines, objects} = outlines(navigation.bookmarks, pages, objects)

    roots = [
      ["<< /Type /Catalog /Pages 2 0 R", names, outlines, " >>"],
      tree,
      ["<< ", metadata, " >>"]
    ]

    {roots, objects}
  end

  defp destination_names(names, _) when map_size(names) == 0, do: []

  defp destination_names(names, pages) do
    entries =
      names
      |> Enum.map(fn {name, {page, left, top}} ->
        {utf16_hex(name, true), destination(pages, page, left, top)}
      end)
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map(fn {hex, dest} -> ["<", hex, "> ", dest, " "] end)

    [" /Names << /Dests << /Names [", entries, "] >> >>"]
  end

  defp destination(pages, page, left, top) do
    [
      "[",
      ref(elem(pages, page - 1)),
      " /XYZ ",
      Layout.number(left),
      " ",
      Layout.number(top),
      " null]"
    ]
  end

  defp outlines([], _, objects), do: {[], objects}

  defp outlines(bookmarks, pages, {root, _} = objects) do
    # Assign IDs in reading order. Folding backwards makes all children
    # available when we encounter their parent.
    nodes =
      bookmarks
      |> Enum.with_index(root + 1)
      |> Enum.reverse()
      |> Enum.reduce([], fn {mark, id}, nodes ->
        {children, siblings} = Enum.split_while(nodes, &(&1.level > mark.level))
        count = Enum.reduce(children, 0, &(&1.count + 1 + &2))

        node = %{
          id: id,
          level: mark.level,
          title: mark.title,
          children: children,
          count: count,
          dest: destination(pages, mark.page, mark.left, mark.top)
        }

        [node | siblings]
      end)

    {^root, objects} =
      add(objects, ["<< /Type /Outlines", children_refs(nodes, length(bookmarks)), " >>"])

    {[" /Outlines ", ref(root)], outline_items(nodes, root, nil, objects)}
  end

  defp children_refs([], _), do: []

  defp children_refs(nodes, count) do
    [" /First ", ref(hd(nodes).id), " /Last ", ref(List.last(nodes).id), " /Count ", int(count)]
  end

  defp outline_items([], _, _, objects), do: objects

  defp outline_items([node | rest], parent, previous, objects) do
    item = [
      "<< /Title <",
      utf16_hex(node.title, true),
      "> /Parent ",
      ref(parent),
      if(previous, do: [" /Prev ", ref(previous)], else: []),
      if(rest == [], do: [], else: [" /Next ", ref(hd(rest).id)]),
      children_refs(node.children, node.count),
      " /Dest ",
      node.dest,
      " >>"
    ]

    {id, objects} = add(objects, item)
    objects = outline_items(node.children, id, nil, objects)
    outline_items(rest, parent, id, objects)
  end

  defp pages(doc, contents) do
    pages = contents ++ Enum.reverse([{doc.ops, doc.links} | doc.finished])

    if doc.page_numbers do
      total = length(pages)

      pages
      |> Enum.with_index(1)
      |> Enum.map_reduce(doc.used, fn {{ops, links}, index}, used ->
        number = number_page(%{doc | ops: [], used: used}, index, total)
        {{[page_commands(doc, ops), number.ops], links}, number.used}
      end)
    else
      {Enum.map(pages, fn {ops, links} -> {page_commands(doc, ops), links} end), doc.used}
    end
  end

  defp page_commands(doc, ops) do
    [
      if(elem(doc.header, 1), do: "/PageHeader Do\n", else: []),
      Enum.reverse(ops),
      if(elem(doc.footer, 1), do: "/PageFooter Do\n", else: [])
    ]
  end

  defp number_page(doc, index, total) do
    style = Layout.style(doc, font: :helvetica, size: 9, align: :right, color: "#526473")
    glyphs = Layout.single_line("#{index} / #{total}", style)

    Layout.draw_text_line(
      doc,
      glyphs,
      style,
      doc.width - doc.left,
      doc.height - doc.top / 2 + 3,
      0
    )
  end

  # Page streams and annotations use IDs from 4. The catalog, page tree,
  # and metadata have reserved IDs 1..3 and can be emitted at the end.
  def write_stream!(path, doc, build) do
    temp = Path.join(Path.dirname(path), ".scribex-#{Base.url_encode64(:rand.bytes(16))}.tmp")
    io = File.open!(temp, [:write, :exclusive, :raw, :binary])

    try do
      try do
        write_bytes!(io, @header, temp)
        output = %{io: io, path: temp, next: 4, offset: byte_size(@header)}

        case build.(%{doc | output: output}) do
          %Scribex{output: %{io: ^io}} = built ->
            {built, contents, navigation} = Navigation.prepare(built)
            finish_stream(flush_page(built), contents, navigation)

          _ ->
            raise ArgumentError, "stream builder must return the supplied document pipeline"
        end
      after
        case File.close(io) do
          :ok -> :ok
          {:error, reason} -> raise File.Error, reason: reason, action: "close", path: temp
        end
      end

      File.rename!(temp, path)
    after
      File.rm(temp)
    end
  end

  def flush_page(%{output: out} = doc) do
    case :file.position(out.io, :cur) do
      {:ok, offset} when offset == out.offset -> :ok
      {:ok, _} -> raise ArgumentError, "stream builder reused a document from a completed page"
      {:error, reason} -> raise File.Error, reason: reason, action: "get position", path: out.path
    end

    {content_id, objects} = add({out.next, []}, stream(page_commands(doc, doc.ops), doc.compress))
    {annots, {next, reversed}} = annotations(doc.links, objects)
    {body, offsets, offset} = pack(Enum.reverse(reversed), out.next, out.offset)
    write_bytes!(out.io, body, out.path)
    page = {content_id, annots, offsets}

    %{
      doc
      | output: %{out | next: next, offset: offset},
        page_index: doc.page_index + 1,
        finished: [page | doc.finished],
        ops: [],
        links: [],
        cursor: Layout.body_top(doc)
    }
  end

  defp finish_stream(%{output: out} = doc, contents, navigation) do
    # Contents pages can be serialized after the body, but precede it in /Kids.
    {front, objects} =
      Enum.map_reduce(contents, {out.next, []}, fn {ops, links}, objects ->
        {id, objects} = add(objects, stream(page_commands(doc, ops), doc.compress))
        {annots, objects} = annotations(links, objects)
        {{id, annots, []}, objects}
      end)

    pages = front ++ Enum.reverse(doc.finished)
    total = length(pages)

    {kids, {objects, used}} =
      pages
      |> Enum.with_index(1)
      |> Enum.map_reduce({objects, doc.used}, fn {{content_id, annots, _}, index},
                                                 {objects, used} ->
        content = ref(content_id)

        {contents, objects, used} =
          if doc.page_numbers do
            footer = number_page(%{doc | used: used}, index, total)
            {id, objects} = add(objects, stream(footer.ops, doc.compress))
            {["[", content, " ", ref(id), "]"], objects, footer.used}
          else
            {content, objects, used}
          end

        {id, objects} = add(objects, page_object(contents, annots))
        {id, {objects, used}}
      end)

    {resources, objects} = resources(doc, used, objects)
    {roots, {_next, reversed}} = roots(doc, kids, resources, navigation, objects)
    offsets = Enum.flat_map(pages, &elem(&1, 2))
    tail = serialize_tail(roots, Enum.reverse(reversed), offsets, out.offset)
    write_bytes!(out.io, tail, out.path)
  end

  defp write_bytes!(io, bytes, path) do
    case :file.write(io, bytes) do
      :ok -> :ok
      {:error, reason} -> raise File.Error, reason: reason, action: "write", path: path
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
    {font, entries} = Scribex.TrueType.Subset.embed(font, entries)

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
      "/CMapName /Scribex-UCS def\n/CMapType 2 def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n",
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

  defp indirect(id, data), do: [int(id), " 0 obj\n", data, "\nendobj\n"]

  defp pack(objects, first_id, offset) do
    {entries, offset} =
      objects
      |> Enum.with_index(first_id)
      |> Enum.map_reduce(offset, fn {data, id}, offset ->
        object = indirect(id, data)
        {{object, offset}, offset + IO.iodata_length(object)}
      end)

    {body, offsets} = Enum.unzip(entries)
    {body, offsets, offset}
  end

  defp serialize_tail(roots, objects, page_offsets, offset) do
    {root_body, root_offsets, offset} = pack(roots, 1, offset)
    {body, offsets, xref_offset} = pack(objects, length(page_offsets) + 4, offset)
    offsets = root_offsets ++ page_offsets ++ offsets
    count = length(offsets) + 1

    [
      root_body,
      body,
      "xref\n0 ",
      int(count),
      "\n0000000000 65535 f \n",
      Enum.map(offsets, fn n -> [String.pad_leading(int(n), 10, "0"), " 00000 n \n"] end),
      "trailer\n<< /Size ",
      int(count),
      " /Root 1 0 R /Info 3 0 R >>\nstartxref\n",
      int(xref_offset),
      "\n%%EOF\n"
    ]
  end
end
