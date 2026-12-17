Code.require_file("lib/playground.ex", __DIR__)

# Read UTF-8 before switching stdout to raw bytes for PDF streams.
source = IO.read(:stdio, 8193)
:ok = :io.setopts(:standard_io, encoding: :latin1)

case Playground.render(source, System.argv() == ["--debug"]) do
  {:ok, pdf} ->
    IO.binwrite(pdf)

  {:error, message} ->
    IO.binwrite("Error: " <> message)
    System.halt(1)
end
