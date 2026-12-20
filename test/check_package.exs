# Run with elixir, outside Mix, against a locally built release archive.
{archive, docs} =
  case System.argv() do
    [archive] -> {archive, nil}
    [archive, docs] -> {archive, docs}
    _ -> raise "usage: elixir test/check_package.exs ARCHIVE [DOC_DIR]"
  end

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

[_, version] = Regex.run(~r/\{<<"version">>,\s*<<"([^"]+)">>\}\./, metadata)

:ok = :erl_tar.extract({:binary, contents}, [:compressed, cwd: String.to_charlist(dir)])

examples =
  ~w(dispatch hyphenation page_layouts invoice resume journal certificate pass financial_report report images svg charts forms multilingual tagged debug advanced_tables shaping archive accessible multipart factur_x)

scripts = Enum.map(examples, &"examples/#{&1}.exs")

for path <-
      ~w(LICENSE CHANGELOG.md README.md COOKBOOK.md assets/scribex.png assets/sRGB-v2-magic.icc assets/hyph-en-us.tex examples/factur-x.xml examples/DejaVuSans-subset.ttf examples/DejaVuSans-LICENSE.txt examples/PirataOne-Regular.ttf examples/PirataOne-OFL.txt examples/NotoSansArabic-subset.ttf examples/NotoSansDevanagari-subset.ttf examples/Noto-OFL.txt mix.exs) ++
        scripts do
  unless File.regular?(Path.join(dir, path)), do: raise("missing package file #{path}")
end

if docs do
  ref = System.get_env("SCRIBEX_SOURCE_REF", "v#{version}")
  banner = "assets/scribex.png"
  png = File.read!(Path.join(dir, banner))
  <<137, "PNG\r\n", 26, 10, _::binary>> = png

  unless File.read!(Path.join(docs, banner)) == png and
           File.read!(Path.join(docs, "readme.html")) =~ ~s(src="#{banner}") do
    raise "documentation does not display the packaged README banner"
  end

  for {page, source} <- [
        {"readme", "README.md"},
        {"cookbook", "COOKBOOK.md"},
        {"changelog", "CHANGELOG.md"},
        {"license", "LICENSE"},
        {"Scribex", "lib/scribex.ex"},
        {"Scribex.Code128", "lib/scribex/code128.ex"},
        {"Scribex.QRCode", "lib/scribex/qr_code.ex"}
      ] do
    html = File.read!(Path.join(docs, page <> ".html"))
    url = "https://github.com/qlamu/Scribex/blob/#{ref}/#{source}#L1"

    unless File.regular?(Path.join(dir, source)) and html =~ ~s(href="#{url}") do
      raise "expected #{page}.html to link to packaged source at #{url}"
    end
  end

  IO.puts("Verified README banner and source links for Scribex #{version}")
end

File.cd!(dir, fn ->
  System.put_env("HEX_OFFLINE", "1")
  System.put_env("MIX_INSTALL_DIR", Path.join(dir, "_install"))
  Mix.install([{:scribex, path: dir}])
  ^version = to_string(Application.spec(:scribex, :vsn))

  for example <- examples do
    output = Path.join(dir, "#{example}.pdf")
    System.argv([output])
    Code.require_file("examples/#{example}.exs")

    header =
      case example do
        name when name in ["archive", "accessible", "factur_x"] -> "%PDF-1.7"
        name when name in ["tagged", "resume"] -> "%PDF-1.5"
        _ -> "%PDF-1.4"
      end

    <<^header::binary-size(8), _::binary>> = File.read!(output)
    IO.puts("Generated #{output} from the unpacked package")
  end
end)
