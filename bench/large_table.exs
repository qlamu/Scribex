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
  Scribex.table(doc, [{"Reference", 130}, {"Description", 230}, {"Units", 90, :right}], rows)
end

opts = [page_numbers: [format: "Page {page} of {total}"]]

{micros, :ok} =
  :timer.tc(fn ->
    case mode do
      "buffered" ->
        Scribex.write!(path, build.(Scribex.new(opts)))

      "stream" ->
        Scribex.write_stream!(path, opts, build)

      "direct" ->
        File.open!(path, [:write, :raw, :binary], fn io ->
          chunk = fn io, data ->
            with :ok <- :file.write(io, data), do: {:ok, io}
          end

          {:ok, ^io} = Scribex.stream_to(io, chunk, opts, build)
          :ok
        end)

      _ ->
        raise ArgumentError, "mode must be buffered, stream or direct"
    end
  end)

rate = round(count * 1_000_000 / max(micros, 1))

IO.puts(
  "#{mode} rows=#{count} elapsed_ms=#{div(micros, 1000)} rows_per_second=#{rate} bytes=#{File.stat!(path).size}"
)
