# Run with elixir, outside Mix, against a locally built release archive.
[archive] = System.argv()
archive = Path.expand(archive)
root = Path.expand("tmp")
File.mkdir_p!(root)
dir = Path.join(root, "consumer-#{Base.url_encode64(:rand.bytes(8), padding: false)}")
File.mkdir!(dir)

{:ok, files} = :erl_tar.extract(String.to_charlist(archive), [:memory])
{_, contents} = List.keyfind!(files, ~c"contents.tar.gz", 0)
{_, metadata} = List.keyfind!(files, ~c"metadata.config", 0)

unless metadata =~ ~r/\{<<"requirements">>,\s*\[\]\}\./,
  do: raise("unexpected package dependencies")

:ok = :erl_tar.extract({:binary, contents}, [:compressed, cwd: String.to_charlist(dir)])

for path <-
      ~w(LICENSE CHANGELOG.md README.md assets/scribex.png mix.exs examples/dispatch.exs examples/page_layouts.exs) do
  unless File.regular?(Path.join(dir, path)), do: raise("missing package file #{path}")
end

File.cd!(dir, fn ->
  System.put_env("HEX_OFFLINE", "1")
  System.put_env("MIX_INSTALL_DIR", Path.join(dir, "_install"))
  Mix.install([{:scribex, path: dir}])

  for example <- ["dispatch", "page_layouts"] do
    output = Path.join(dir, "#{example}.pdf")
    System.argv([output])
    Code.require_file("examples/#{example}.exs")
    <<"%PDF-1.4", _::binary>> = File.read!(output)
    IO.puts("Generated #{output} from the unpacked package")
  end
end)
