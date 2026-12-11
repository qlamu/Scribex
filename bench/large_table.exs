# Run in a fresh VM under /usr/bin/time -l (macOS) or -v (Linux) to measure peak RSS.
[mode, path, count] = System.argv()
count = String.to_integer(count)
if count < 0, do: raise(ArgumentError, "row count must be nonnegative")

rows =
  if count == 0 do
    []
  else
    Stream.map(1..count, fn i -> ["EXP-#{i}", "Shipment #{i}", rem(i, 17) + 1] end)
  end

build = fn doc ->
  SimplePDF.table(doc, [{"Reference", 130}, {"Description", 230}, {"Units", 90, :right}], rows)
end

case mode do
  "buffered" -> SimplePDF.write!(path, build.(SimplePDF.new(page_numbers: true)))
  "stream" -> SimplePDF.write_stream!(path, [page_numbers: true], build)
end
