defmodule Scribex.Writer do
  @moduledoc false
  alias Scribex.{Debug, Font, Layout, Navigation, Page, PDFA, Tagging}

  @empty_form %{font: nil, names: MapSet.new(), ids: []}
  @header <<"%PDF-1.4\n%", 226, 227, 207, 211, "\n">>

  defp header(doc) when doc.pdfa != false or doc.pdfua != false,
    do: <<"%PDF-1.7\n%", 226, 227, 207, 211, "\n">>

  # Column header Scope was introduced in PDF 1.5.
  defp header(%{tagged: true}), do: <<"%PDF-1.5\n%", 226, 227, 207, 211, "\n">>
  defp header(_), do: @header

  def document(doc) do
    {doc, contents, navigation} = Navigation.prepare(doc)
    {pages, used} = pages(doc, contents, navigation.layouts)

    {resources, objects} = resources(doc, used, navigation.layouts, {first_object(doc), []})

    {kids, {objects, form}} =
      pages
      |> Enum.map_reduce({objects, @empty_form}, fn {commands, links, layout, index, tags},
                                                    {objects, form} ->
        {stream_id, objects} = add(objects, stream(commands, doc.compress))

        {annots, owners, objects, form} = annotations(links, objects, form, doc)

        {page_id, objects} =
          add(objects, page_object(ref(stream_id), annots, layout, doc, index))

        {{page_id, tags, owners}, {objects, form}}
      end)

    {roots, {_next, reversed}} = roots(doc, kids, resources, navigation, form, objects)

    header = header(doc)
    digest = PDFA.digest(doc.pdfa)
    [header, serialize_tail(roots, Enum.reverse(reversed), [], byte_size(header), digest)]
  end

  # Resolve names after the body and page numbers have registered their fonts.
  # Each distinct region has a single clipped form shared by matching pages.
  defp draw_regions(doc, used, layouts) do
    page = %{doc | tagged: false, used: used, ops: [], finished: [], output: nil, links: []}

    regions =
      for layout <- Enum.uniq(layouts),
          key <- [:header, :footer],
          name = Page.region_name(layout, doc.initial_layout, key),
          name != nil,
          do: {name, layout, key}

    regions
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.map_reduce(page, fn {name, layout, key}, page ->
      {height, draw} = Map.fetch!(layout, key)
      y = if key == :header, do: layout.top, else: Layout.body_bottom(layout)
      canvas = %{Map.merge(page, layout) | cursor: y, ops: []}
      drawn = Layout.draw_positioned(canvas, y, draw, name)

      box = [
        layout.left,
        layout.height - y - height,
        layout.width - layout.left,
        layout.height - y
      ]

      {{name, box, Enum.reverse(drawn.ops)}, Layout.copy_resources(page, drawn)}
    end)
  end

  defp resources(doc, used, layouts, objects) do
    {regions, doc} = draw_regions(doc, used, layouts)

    {fonts, objects} =
      doc.used
      |> Enum.sort_by(fn {_, {tag, _}} -> tag end)
      |> Enum.map_reduce(objects, fn {key, {tag, used}}, objects ->
        if (doc.pdfa || doc.pdfua) && Font.standard?(key),
          do:
            raise(
              ArgumentError,
              "#{if doc.pdfa, do: "PDF/A", else: "PDF/UA"} requires embedded fonts. Replace #{inspect(key)} with a registered TrueType font"
            )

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

    {states, objects} = graphics_resources(doc.opacities, objects, &opacity/2)
    {shadings, objects} = graphics_resources(doc.shadings, objects, &add(&2, shading(&1)))
    ids = Map.new(shadings)

    {strokes, objects} =
      graphics_resources(
        doc.gradient_strokes,
        objects,
        &gradient_stroke(&1, &2, ids, doc.compress)
      )

    shared = [
      "<< /Font << ",
      fonts,
      " >>",
      resource_dict("ExtGState", states),
      resource_dict("Shading", shadings),
      " /XObject << ",
      images,
      references(strokes)
    ]

    # A component can reference earlier components. Give each form only the
    # component names it actually uses, keeping the resource graph acyclic.
    components = doc.components |> Map.values() |> Enum.sort_by(& &1.tag)

    refs =
      components
      |> Enum.with_index(elem(objects, 0))
      |> Map.new(fn {form, id} -> {form.tag, ["/", form.tag, " ", ref(id), " "]} end)

    objects =
      Enum.reduce(components, objects, fn form, objects ->
        PDFA.check_commands!(doc.pdfa, form.commands)
        dependencies = Enum.map(form.dependencies, &Map.fetch!(refs, &1))
        box = [0, 0, form.width, form.height]

        {_, objects} =
          add(
            objects,
            form_stream(form.commands, box, [shared, dependencies, " >> >>"], doc.compress)
          )

        objects
      end)

    shared = [shared, Enum.map(components, &Map.fetch!(refs, &1.tag))]

    {forms, objects} =
      Enum.map_reduce(regions, objects, fn {name, box, commands}, objects ->
        PDFA.check_commands!(doc.pdfa, commands)

        {id, objects} = add(objects, form_stream(commands, box, [shared, " >> >>"], doc.compress))

        {["/", name, " ", ref(id), " "], objects}
      end)

    {[shared, forms, " >> >>"], objects}
  end

  defp form_stream(commands, box, resources, compress) do
    dict = [
      " /Type /XObject /Subtype /Form /BBox [",
      Enum.map_join(box, " ", &Layout.number/1),
      "]",
      if(resources == [], do: [], else: [" /Resources ", resources])
    ]

    stream(commands, compress, dict)
  end

  defp graphics_resources(entries, objects, encode) do
    entries
    |> Enum.sort_by(&elem(&1, 1))
    |> Enum.map_reduce(objects, fn {key, tag}, objects ->
      {id, objects} = encode.(key, objects)
      {{tag, id}, objects}
    end)
  end

  defp resource_dict(_, []), do: []
  defp resource_dict(type, entries), do: [" /", type, " << ", references(entries), " >>"]

  defp references(entries),
    do: Enum.map(entries, fn {tag, id} -> ["/", tag, " ", ref(id), " "] end)

  # A pattern's matrix is relative to the parent stream's default coordinates.
  # A local form lets a stroke follow any placement, including nested transforms.
  defp gradient_stroke({tag, matrix, box, commands}, objects, ids, compress) do
    resources = [
      "<< /Pattern << /Ink << /Type /Pattern /PatternType 2 /Matrix [",
      matrix,
      "] /Shading ",
      ref(Map.fetch!(ids, tag)),
      " >> >> >>"
    ]

    add(objects, form_stream(commands, box, resources, compress))
  end

  defp opacity({fill, stroke}, objects) do
    add(objects, [
      "<< /Type /ExtGState /ca ",
      Layout.number(fill),
      " /CA ",
      Layout.number(stroke),
      " >>"
    ])
  end

  # A gray luminosity group supplies alpha without painting a background.
  defp opacity({:mask, shading, matrix, box}, objects) do
    dict = [
      " /Type /XObject /Subtype /Form /BBox [",
      box,
      "]",
      " /Group << /S /Transparency /I true /CS /DeviceGray >>",
      " /Resources << /Shading << /Alpha ",
      shading(shading, "DeviceGray"),
      " >> >>"
    ]

    {id, objects} = add(objects, stream([matrix, " cm /Alpha sh\n"], false, dict))
    add(objects, ["<< /Type /ExtGState /SMask << /S /Luminosity /G ", ref(id), " >> >>"])
  end

  defp shading({type, coords, colors}, space \\ "DeviceRGB") do
    [
      "<< /ShadingType ",
      int(type),
      " /ColorSpace /",
      space,
      " /Coords [",
      coords,
      "] /Extend [true true] /Function ",
      gradient(colors),
      " >>"
    ]
  end

  defp gradient({:stops, [{_, from, to}]}), do: gradient([from, to])

  defp gradient({:stops, intervals}) do
    bounds = intervals |> Enum.drop(-1) |> Enum.map_join(" ", &Layout.number(elem(&1, 0)))
    functions = Enum.map(intervals, fn {_, from, to} -> gradient([from, to]) end)
    stitch(functions, bounds)
  end

  defp gradient([from, to]) do
    ["<< /FunctionType 2 /Domain [0 1] /C0 [", from, "] /C1 [", to, "] /N 1 >>"]
  end

  defp gradient(colors) do
    intervals = length(colors) - 1
    functions = colors |> Enum.chunk_every(2, 1, :discard) |> Enum.map(&gradient/1)
    bounds = Enum.map_join(1..(intervals - 1), " ", &Layout.number(&1 / intervals))
    stitch(functions, bounds)
  end

  defp stitch(functions, bounds) do
    [
      "<< /FunctionType 3 /Domain [0 1] /Functions [",
      functions,
      "] /Bounds [",
      bounds,
      "] /Encode [",
      List.duplicate("0 1 ", length(functions)),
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
      # DCTDecode reads the Adobe transform from APP14. Invert all four ink channels.
      if(space == "/DeviceCMYK", do: " /Decode [1 0 1 0 1 0 1 0]", else: []),
      mask
    ]

    stream(data, false, dict)
  end

  defp page_object(contents, annots, layout, doc, index) do
    [
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ",
      Layout.number(layout.width),
      " ",
      Layout.number(layout.height),
      "] /Contents ",
      contents,
      annots,
      if(doc.pdfa, do: " /Resources 4 0 R", else: []),
      if(doc.tagged, do: [" /StructParents ", int(page_key(index - 1)), " /Tabs /S"], else: []),
      " >>"
    ]
  end

  # Page numbers are unknown at flush time (contents can be prepended).
  # Even keys index MCID arrays, odd keys point directly to annotation owners.
  defp page_key(index), do: index * 2
  defp annotation_key(id), do: id * 2 + 1

  defp annotations([], objects, form, _), do: {[], [], objects, form}

  defp annotations(items, objects, form, doc) do
    {entries, {objects, form}} =
      Enum.flat_map_reduce(Enum.reverse(items), {objects, form}, fn {item, rect}, {acc, form} ->
        if match?(%{name: _}, item) and MapSet.member?(form.names, item.name),
          do: raise(ArgumentError, "duplicate form field #{inspect(item.name)}")

        {entries, acc, form} = annotation(item, rect, acc, form, doc)
        {entries, {acc, form}}
      end)

    refs = for {_, id} <- entries, do: [ref(id), " "]
    owners = for {item, id} <- entries, doc.tagged, do: {item.structure, id}
    {[" /Annots [", refs, "]"], owners, objects, form}
  end

  defp add_annotation({id, _} = objects, subtype, rect, attrs, doc) do
    add(objects, [
      "<< /Type /Annot /Subtype /",
      subtype,
      " /Rect [",
      Enum.map_join(rect, " ", &Layout.number/1),
      "] ",
      attrs,
      if(doc.tagged, do: [" /StructParent ", int(annotation_key(id))], else: []),
      " >>"
    ])
  end

  defp annotation(%{type: :note} = note, rect, objects, form, doc) do
    dict = [
      "/Name /Note /Open false /T ",
      text_string(note.title),
      " /Contents ",
      text_string(note.contents)
    ]

    {id, objects} = add_annotation(objects, "Text", rect, dict, doc)
    {[{note, id}], objects, form}
  end

  defp annotation(%{type: :radio} = group, [x, _, right, top], objects, form, doc) do
    size = right - x
    {off, on, {next, _} = objects} = radio_appearances(objects, size, doc.compress)
    # The parent follows its consecutive widgets. Only it belongs in /Fields.
    parent = next + length(group.choices)

    {entries, objects} =
      group.choices
      |> Enum.with_index()
      |> Enum.map_reduce(objects, fn {choice, index}, objects ->
        y = top - index * group.spacing
        state = if choice.value == group.value, do: choice.value, else: "Off"
        label = text_string(choice.label)

        attrs = [
          "/F 4 /Parent ",
          ref(parent),
          " /TU ",
          label,
          " /Contents ",
          label,
          " /AS /",
          state,
          " /AP << /N << /Off ",
          ref(off),
          " /",
          choice.value,
          " ",
          ref(on),
          " >> >>"
        ]

        {id, objects} = add_annotation(objects, "Widget", [x, y - size, right, y], attrs, doc)
        {{choice, id}, objects}
      end)

    kids = for {_, id} <- entries, do: [ref(id), " "]

    {^parent, objects} =
      add(objects, [
        "<< /FT /Btn /Ff 49152 /T ",
        text_string(group.name),
        " /TU ",
        text_string(group.label),
        " /V /",
        group.value,
        " /DV /",
        group.value,
        " /Kids [",
        kids,
        "] >>"
      ])

    {entries, objects, register_field(form, group.name, parent)}
  end

  defp annotation(%{name: name} = field, rect, objects, form, %{compress: compress} = doc) do
    {form, objects} = form_resources(form, field, doc, objects)
    [x, y, right, top] = rect
    {attrs, objects} = widget(field, right - x, top - y, form.font, objects, compress)

    dict = [
      "/F 4 /T ",
      text_string(name),
      " /TU ",
      text_string(field.label),
      " /MK << /BC [0.4] /BG [1] >> /BS << /W 1 /S /S >> ",
      attrs
    ]

    {id, objects} = add_annotation(objects, "Widget", rect, dict, doc)
    {[{field, id}], objects, register_field(form, name, id)}
  end

  defp annotation(link, rect, objects, form, doc) do
    {target, contents} =
      case link do
        %{target: target, element: {_, "Link", label}} ->
          if doc.pdfa, do: PDFA.check_string!(label, "link contents")
          {target, [" /Contents ", text_string(label)]}

        target ->
          {target, []}
      end

    print = if doc.pdfa, do: "/F 4 ", else: []

    {id, objects} =
      add_annotation(
        objects,
        "Link",
        rect,
        [print, "/Border [0 0 0] ", link_action(target), contents],
        doc
      )

    {[{link, id}], objects, form}
  end

  defp register_field(form, name, id),
    do: %{form | names: MapSet.put(form.names, name), ids: [id | form.ids]}

  defp radio_appearances(objects, size, compress) do
    center = size / 2
    circle = fn radius -> Layout.ellipse_path(%{height: size}, center, center, radius, radius) end
    ring = ["q 1 g 0.25 G ", Layout.number(size * 0.08), " w ", circle.(size * 0.46), "B Q\n"]
    dot = ["q 0 g ", circle.(size * 0.25), "f Q\n"]
    {off, objects} = appearance(objects, size, size, ring, [], compress)
    {on, objects} = appearance(objects, size, size, [ring, dot], [], compress)
    {off, on, objects}
  end

  defp form_resources(%{font: id} = form, _, _, objects) when not is_nil(id),
    do: {form, objects}

  defp form_resources(form, %{type: :checkbox}, doc, objects)
       when doc.pdfua == :ua1 or doc.form_font != :helvetica,
       do: {form, objects}

  defp form_resources(form, _, doc, objects) do
    face = Font.lookup!(doc, doc.form_font)
    encoding = if is_atom(face), do: %{}, else: face.field_encoding
    {id, objects} = font(face, encoding, doc.compress, objects)
    {%{form | font: id}, objects}
  end

  defp variable_type(%{type: :select, choices: choices}) do
    options = for choice <- choices, do: [text_string(choice), " "]
    ["/FT /Ch /Ff 131072 /Opt [", options, "]"]
  end

  defp variable_type(%{multiline: true}), do: "/FT /Tx /Ff 4096"
  defp variable_type(_), do: "/FT /Tx"

  defp widget(%{lines: lines} = field, w, h, font_id, objects, compress) do
    da = ["/Helv ", Layout.number(field.size), " Tf 0 g"]
    value = text_string(field.value)
    leading = field.size * 1.2
    baseline = if field.multiline, do: h - 2 - field.size * 0.95, else: h / 2 - field.size * 0.35
    visible = Enum.take(lines, max(1, floor((h - 4) / leading + 1.0e-8)))

    runs =
      Enum.map_intersperse(visible, " T* ", fn line -> ["<", Base.encode16(line), "> Tj"] end)

    commands = [
      frame(w, h),
      "/Tx BMC q 3 2 ",
      Layout.number(w - 6),
      " ",
      Layout.number(h - 4),
      " re W n BT ",
      da,
      if(field.multiline, do: [" ", Layout.number(leading), " TL"], else: []),
      " 4 ",
      Layout.number(baseline),
      " Td ",
      runs,
      " ET Q EMC\n"
    ]

    {ap, objects} = appearance(objects, w, h, commands, field_resources(font_id), compress)

    {[
       variable_type(field),
       " /DA (",
       da,
       ") /V ",
       value,
       " /DV ",
       value,
       " /AP << /N ",
       ref(ap),
       " >>"
     ], objects}
  end

  defp widget(%{type: :checkbox, checked: checked}, w, h, _, objects, compress) do
    state = if checked, do: "/Yes", else: "/Off"

    mark = [
      "q ",
      Layout.number(w),
      " 0 0 ",
      Layout.number(h),
      " 0 0 cm 0 G 0.11 w 1 J 1 j 0.22 0.51 m 0.42 0.29 l 0.79 0.72 l S Q\n"
    ]

    box = frame(w, h)
    {off, objects} = appearance(objects, w, h, box, [], compress)
    {on, objects} = appearance(objects, w, h, [box, mark], [], compress)

    {[
       "/FT /Btn /V ",
       state,
       " /DV ",
       state,
       " /AS ",
       state,
       " /AP << /N << /Off ",
       ref(off),
       " /Yes ",
       ref(on),
       " >> >>"
     ], objects}
  end

  defp frame(w, h) do
    ["q 1 g 0.4 G 1 w 0.5 0.5 ", Layout.number(w - 1), " ", Layout.number(h - 1), " re B Q\n"]
  end

  defp appearance(objects, w, h, commands, resources, compress) do
    add(objects, form_stream(commands, [0, 0, w, h], resources, compress))
  end

  defp field_resources(font_id), do: ["<< /Font << /Helv ", ref(font_id), " >> >>"]

  defp acroform(%{ids: []}), do: []

  defp acroform(%{ids: ids, font: font}) do
    fields = Enum.map(Enum.reverse(ids), &[ref(&1), " "])

    [
      " /AcroForm << /Fields [",
      fields,
      "]",
      if(font, do: [" /DR ", field_resources(font), " /DA (/Helv 11 Tf 0 g)"], else: []),
      " >>"
    ]
  end

  defp text_string(text), do: ["<", utf16_hex(text, true), ">"]

  defp link_action(uri) when is_binary(uri),
    do: ["/A << /S /URI /URI <", Base.encode16(uri), "> >>"]

  defp link_action(target), do: ["/Dest <", utf16_hex(Navigation.name(target), true), ">"]

  defp roots(doc, tagged_pages, resources, navigation, form, objects) do
    kids = Enum.map(tagged_pages, &elem(&1, 0))
    {structure, objects} = structure(doc, tagged_pages, navigation.front, objects)
    language = if doc.lang, do: [" /Lang (", doc.lang, ")"], else: []

    # PDF/A requires explicit page resources. Reserve object 4 so all pages
    # can reference one dictionary before streaming has discovered every font.
    {inherited, extra} =
      if doc.pdfa, do: {[], [resources]}, else: {[" /Resources ", resources], []}

    tree = [
      "<< /Type /Pages /Count ",
      int(length(kids)),
      " /Kids [",
      Enum.map(kids, &[ref(&1), " "]),
      "]",
      inherited,
      " >>"
    ]

    metadata =
      Enum.map([Title: doc.title, Author: doc.author], fn {key, value} ->
        ["/", Atom.to_string(key), " <", utf16_hex(value, true), "> "]
      end)

    pages = List.to_tuple(kids)
    {names, objects} = names(navigation.names, pages, doc.attachments, doc.compress, objects)
    {outlines, objects} = outlines(navigation.bookmarks, pages, objects)

    {profile, objects} = profile(doc, objects)

    roots = [
      [
        "<< /Type /Catalog /Pages 2 0 R",
        names,
        outlines,
        acroform(form),
        language,
        structure,
        profile,
        " >>"
      ],
      tree,
      ["<< ", metadata, " >>"]
    ]

    {roots ++ extra, objects}
  end

  defp metadata(doc, objects),
    do: add(objects, stream(Scribex.Metadata.xmp(doc), false, " /Type /Metadata /Subtype /XML"))

  defp profile(%{pdfa: false, pdfua: false}, objects), do: {[], objects}

  defp profile(%{pdfua: :ua1} = doc, objects) do
    {xmp, objects} = metadata(doc, objects)
    {[" /Metadata ", ref(xmp), " /ViewerPreferences << /DisplayDocTitle true >>"], objects}
  end

  defp profile(doc, objects) do
    {xmp, objects} = metadata(doc, objects)
    {icc, objects} = add(objects, stream(PDFA.profile(), doc.compress, " /N 3"))

    catalog = [
      " /Metadata ",
      ref(xmp),
      " /OutputIntents [<< /Type /OutputIntent /S /GTS_PDFA1",
      " /OutputConditionIdentifier (sRGB IEC61966-2.1) /DestOutputProfile ",
      ref(icc),
      " >>]"
    ]

    {catalog, objects}
  end

  defp structure(%{tagged: false}, _, _, objects), do: {[], objects}

  defp structure(_, pages, front, {root, _} = objects) do
    # Assign object IDs on first encounter. Encode each page's parent
    # array immediately so the reverse index doesn't need a second tree.
    document = root + 1
    tree = %{nodes: %{}, order: [], front: [], body: [], document: document}

    {nums, tree} =
      pages
      |> Enum.with_index()
      |> Enum.map_reduce(tree, fn {{page, paths, owners}, index}, tree ->
        section = if index < front, do: :front, else: :body

        {parents, tree} =
          paths
          |> Enum.with_index()
          |> Enum.map_reduce(tree, fn {path, mcid}, tree ->
            {id, tree} = add_path(tree, path, {page, mcid}, section)
            {[ref(id), " "], tree}
          end)

        {annotations, tree} =
          Enum.map_reduce(owners, tree, fn {path, obj}, tree ->
            {id, tree} = add_path(tree, path, {:objr, page, obj}, section)
            {{annotation_key(obj), ref(id)}, tree}
          end)

        {[{page_key(index), IO.iodata_to_binary(["[", parents, "]"])} | annotations], tree}
      end)

    entries = nums |> List.flatten() |> Enum.sort()
    {last, _} = List.last(entries)
    nums = Enum.map(entries, fn {key, value} -> [int(key), " ", value, " "] end)
    children = Enum.sort(tree.front) ++ Enum.sort(tree.body)
    refs = Enum.map(children, fn {_, id} -> [ref(id), " "] end)

    {^root, objects} =
      add(objects, [
        "<< /Type /StructTreeRoot /K [",
        ref(document),
        "] /ParentTree << /Nums [",
        nums,
        "] >> /ParentTreeNextKey ",
        int(last + 1),
        " >>"
      ])

    {^document, objects} =
      add(objects, [
        "<< /Type /StructElem /S /Document /P ",
        ref(root),
        " /K [",
        refs,
        "] >>"
      ])

    objects =
      Enum.reduce(Enum.reverse(tree.order), objects, fn key, objects ->
        {id, role, attrs, parent, reversed} = Map.fetch!(tree.nodes, key)

        content =
          Enum.map(Enum.reverse(reversed), fn
            {:objr, page, obj} -> ["<< /Type /OBJR /Pg ", ref(page), " /Obj ", ref(obj), " >> "]
            {page, mcid} -> ["<< /Type /MCR /Pg ", ref(page), " /MCID ", int(mcid), " >> "]
            child -> [ref(child), " "]
          end)

        dict = [
          "<< /Type /StructElem /S /",
          role,
          " /P ",
          ref(parent),
          attributes(role, attrs),
          " /K [",
          content,
          "] >>"
        ]

        {^id, objects} = add(objects, IO.iodata_to_binary(dict))
        objects
      end)

    {[" /MarkInfo << /Marked true >> /StructTreeRoot ", ref(root)], objects}
  end

  # A split cell or paragraph has one parent, with a content reference for
  # each fragment. Register ancestors only on the first encounter.
  defp add_path(tree, [{key, role, attrs} | rest], child, section) do
    case Map.fetch(tree.nodes, key) do
      {:ok, {id, _, _, parent, kids}} ->
        node = {id, role, attrs, parent, [child | kids]}
        {id, %{tree | nodes: Map.put(tree.nodes, key, node)}}

      :error ->
        id = tree.document + 1 + map_size(tree.nodes)
        # Reserve the ID before allocating any missing ancestors.
        tree = %{tree | nodes: Map.put(tree.nodes, key, nil), order: [key | tree.order]}

        {parent, tree} =
          case rest do
            [] -> {tree.document, Map.update!(tree, section, &[{key, id} | &1])}
            _ -> add_path(tree, rest, id, section)
          end

        node = {id, role, attrs, parent, [child]}
        {id, %{tree | nodes: Map.put(tree.nodes, key, node)}}
    end
  end

  defp attributes(role, alt) when role in ["Figure", "Form", "Annot", "Link"],
    do: [" /Alt ", text_string(alt)]

  defp attributes("TH", {:group, cols}),
    do: [" /A << /O /Table /Scope /Row /ColSpan ", int(cols), " >>"]

  defp attributes("TH", _), do: " /A << /O /Table /Scope /Column >>"
  defp attributes("TD", {1, 1}), do: []

  defp attributes("TD", {rows, cols}),
    do: [" /A << /O /Table /RowSpan ", int(rows), " /ColSpan ", int(cols), " >>"]

  defp attributes(_, _), do: []

  defp names(destinations, pages, files, compress, objects) do
    {entries, objects} =
      files
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map_reduce(objects, fn {name, file}, acc ->
        key = ["<", Base.encode16(name), ">"]

        dict = [
          " /Type /EmbeddedFile /Subtype /",
          String.replace(file.mime, "/", "#2F"),
          file_params(file.association, file.data)
        ]

        {data, acc} = add(acc, stream(file.data, compress, dict))

        spec = [
          "<< /Type /Filespec /F ",
          key,
          file_details(name, file.association),
          " /EF << /F ",
          ref(data),
          " >> >>"
        ]

        {id, acc} = add(acc, spec)
        {{key, ref(id), file.association}, acc}
      end)

    dests = destination_names(destinations, pages)
    pairs = for {key, id, _} <- entries, do: [key, " ", id, " "]
    embedded = if entries == [], do: [], else: [" /EmbeddedFiles << /Names [", pairs, "] >>"]
    associated = for {_, id, association} <- entries, association != nil, do: [id, " "]

    names =
      if dests == [] and embedded == [], do: [], else: [" /Names <<", dests, embedded, " >>"]

    catalog = if associated == [], do: names, else: [names, " /AF [", associated, "]"]
    {catalog, objects}
  end

  # In PDF/A-3 a Params dictionary must include a real modification date.
  defp file_params(%{modified_at: nil}, _), do: []
  defp file_params(nil, bytes), do: [" /Params << /Size ", int(byte_size(bytes)), " >>"]

  defp file_params(%{modified_at: date}, bytes),
    do: [" /Params << /Size ", int(byte_size(bytes)), " /ModDate (", date, ") >>"]

  defp file_details(_, nil), do: []

  defp file_details(name, association) do
    description = if association.factur_x, do: "Factur-X invoice data", else: name

    [
      " /UF ",
      text_string(name),
      " /Desc ",
      text_string(description),
      " /AFRelationship /",
      association.relationship
    ]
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

    [" /Dests << /Names [", entries, "] >>"]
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

  defp pages(doc, contents, layouts) do
    pages = contents ++ Enum.reverse([{doc.ops, doc.links} | doc.finished])
    total = length(pages)

    pages
    |> Enum.zip(layouts)
    |> Enum.with_index(1)
    |> Enum.map_reduce(doc.used, fn {{{ops, links}, layout}, index}, used ->
      {number, used} = Page.number(doc, layout, used, index, total)
      {commands, tags} = page_commands(doc, layout, ops)
      {{[commands, Tagging.artifact(doc.tagged, number)], links, layout, index, tags}, used}
    end)
  end

  defp page_commands(doc, layout, ops) do
    {body, tags} = Tagging.page(doc.tagged, ops)
    PDFA.check_commands!(doc.pdfa, body)

    region = fn key ->
      name = Page.region_name(layout, doc.initial_layout, key)
      Tagging.artifact(doc.tagged, region_command(name))
    end

    guides = if doc.debug, do: Tagging.artifact(doc.tagged, Debug.page(layout)), else: []
    {[region.(:header), body, region.(:footer), guides], tags}
  end

  defp region_command(nil), do: []
  defp region_command(name), do: ["/", name, " Do\n"]

  # IDs 1..3 are the catalog, page tree and Info. PDF/A also reserves 4.
  defp first_object(%{pdfa: profile}) when profile in [:a2b, :a3b], do: 5
  defp first_object(_), do: 4

  def write_stream!(path, doc, build) do
    temp = Path.join(Path.dirname(path), ".scribex-#{Base.url_encode64(:rand.bytes(16))}.tmp")
    io = File.open!(temp, [:write, :exclusive, :raw, :binary])

    try do
      try do
        {:ok, _} = stream_to(io, &write_bytes!(&1, &2, temp), doc, build)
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

  # Only the builder process can advance this stream. Keep the current offset
  # and sink outside the immutable document so old copies cannot replay writes
  # or retain previous sink states. Nested builds each have their own key.
  def stream_to(state, chunk, doc, build) do
    key = make_ref()
    header = header(doc)

    output = %{
      key: key,
      digest: PDFA.digest(doc.pdfa),
      form: @empty_form,
      next: first_object(doc),
      offset: byte_size(header)
    }

    try do
      state = emit!(key, chunk, state, header)
      Process.put(key, {output.offset, chunk, state})

      case build.(%{doc | output: output}) do
        %Scribex{output: %{key: ^key}} = built ->
          {built, contents, navigation} = Navigation.prepare(built)
          finish_stream(flush_page(built), contents, navigation)

        _ ->
          raise ArgumentError, "stream builder must return the supplied document pipeline"
      end
    catch
      {^key, reason, state} -> {:error, reason, state}
    after
      Process.delete(key)
    end
  end

  defp take_sink!(%{key: key, offset: offset}) do
    case Process.get(key) do
      {^offset, chunk, state} ->
        # Invalidate the document before calling application code.
        Process.delete(key)
        {chunk, state}

      nil ->
        raise ArgumentError,
              "use the streaming document inside its builder in the calling process"

      _ ->
        raise ArgumentError, "stream builder reused a document from a completed page"
    end
  end

  defp emit!(key, chunk, state, bytes) do
    case chunk.(state, bytes) do
      {:ok, updated} -> updated
      {:error, reason} -> throw({key, reason, state})
      _ -> raise ArgumentError, "chunk callback must return {:ok, state} or {:error, reason}"
    end
  end

  def flush_page(%{output: out} = doc) do
    {chunk, state} = take_sink!(out)
    {commands, tags} = page_commands(doc, hd(doc.layouts), doc.ops)
    {content_id, objects} = add({out.next, []}, stream(commands, doc.compress))

    {annots, owners, {next, reversed}, form} = annotations(doc.links, objects, out.form, doc)
    {body, offsets, offset} = pack(Enum.reverse(reversed), out.next, out.offset)
    updated = emit!(out.key, chunk, state, body)
    Process.put(out.key, {offset, chunk, updated})
    page = {content_id, annots, offsets, tags, owners}

    %{
      doc
      | output: %{
          out
          | form: form,
            next: next,
            offset: offset,
            digest: PDFA.update(out.digest, body)
        },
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
        {commands, tags} = page_commands(doc, doc.initial_layout, ops)
        {id, objects} = add(objects, stream(commands, doc.compress))

        {annots, owners, objects, _} = annotations(links, objects, @empty_form, doc)
        {{id, annots, [], tags, owners}, objects}
      end)

    pages = front ++ Enum.reverse(doc.finished)
    total = length(pages)

    {kids, {objects, used}} =
      pages
      |> Enum.zip(navigation.layouts)
      |> Enum.with_index(1)
      |> Enum.map_reduce({objects, doc.used}, fn {{{content_id, annots, _, tags, owners}, layout},
                                                  index},
                                                 {objects, used} ->
        content = ref(content_id)
        {number, used} = Page.number(doc, layout, used, index, total)

        {contents, objects} =
          if number == [] do
            {content, objects}
          else
            {id, objects} =
              add(objects, stream(Tagging.artifact(doc.tagged, number), doc.compress))

            {["[", content, " ", ref(id), "]"], objects}
          end

        {id, objects} = add(objects, page_object(contents, annots, layout, doc, index))
        {{id, tags, owners}, {objects, used}}
      end)

    {resources, objects} = resources(doc, used, navigation.layouts, objects)
    {roots, {_next, reversed}} = roots(doc, kids, resources, navigation, out.form, objects)
    offsets = Enum.flat_map(pages, &elem(&1, 2))
    tail = serialize_tail(roots, Enum.reverse(reversed), offsets, out.offset, out.digest)
    {chunk, state} = take_sink!(out)
    {:ok, emit!(out.key, chunk, state, tail)}
  end

  defp write_bytes!(io, bytes, path) do
    case :file.write(io, bytes) do
      :ok -> {:ok, io}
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
            ["<", Base.encode16(<<cid::16>>), "> <", utf16_hex(Font.source(cp), false), ">\n"]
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

  defp serialize_tail(roots, objects, page_offsets, offset, digest) do
    {root_body, root_offsets, offset} = pack(roots, 1, offset)
    {body, offsets, xref_offset} = pack(objects, length(page_offsets) + length(roots) + 1, offset)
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
      " /Root 1 0 R /Info 3 0 R",
      PDFA.trailer(PDFA.update(digest, [root_body, body])),
      " >>\nstartxref\n",
      int(xref_offset),
      "\n%%EOF\n"
    ]
  end
end
