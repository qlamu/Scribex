# mix run examples/multipart.exs shipments.pdf
# A local stand-in for an object store. Each part is a separate file.
alias Scribex, as: PDF

output = List.first(System.argv()) || "shipments.pdf"

storage = [
  # Small for this demonstration. Use the provider's part size in production.
  part_size: 4096,
  start: fn ->
    directory = output <> "." <> Base.url_encode64(:rand.bytes(9))
    with :ok <- File.mkdir(directory), do: {:ok, directory}
  end,
  upload_part: fn directory, number, bytes ->
    path = Path.join(directory, Integer.to_string(number))
    with :ok <- File.write(path, bytes, [:exclusive]), do: {:ok, path}
  end,
  complete: fn directory, parts ->
    # A real store assembles the object remotely from ordered part receipts.
    object = Path.join(directory, "object")

    File.open!(object, [:write, :binary], fn io ->
      for {_, part} <- parts do
        :ok = IO.binwrite(io, File.read!(part))
      end
    end)

    File.rename!(object, output)
    File.rm_rf!(directory)
    {:ok, length(parts)}
  end,
  abort: fn directory ->
    File.rm_rf!(directory)
    :ok
  end
]

{:ok, count} =
  PDF.Multipart.upload(storage, [page_numbers: true, title: "Shipments"], fn doc ->
    rows = Stream.map(1..500, fn n -> ["EXP-#{n}", rem(n, 17) + 1] end)
    PDF.table(doc, [{"Shipment", 240}, {"Units", 90, :right}], rows)
  end)

IO.puts("Assembled #{count} parts into #{output}")
