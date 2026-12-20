defmodule Scribex.MixProject do
  use Mix.Project

  @version "1.15.0"
  @source_url "https://github.com/qlamu/Scribex"

  def project do
    [
      app: :scribex,
      version: @version,
      elixir: "~> 1.15",
      name: "Scribex",
      test_ignore_filters: ["test/check_package.exs"],
      description:
        "Generate PDFs in pure Elixir with flowing text, tables, graphics, optional tagging and streaming output.",
      source_url: @source_url,
      package: [
        licenses: ["MIT"],
        links: %{
          "GitHub" => @source_url,
          "Changelog" => "https://hexdocs.pm/scribex/changelog.html"
        },
        files:
          ~w(lib/**/*.ex examples/*.exs examples/factur-x.xml examples/DejaVuSans-subset.ttf examples/DejaVuSans-LICENSE.txt examples/PirataOne-Regular.ttf examples/PirataOne-OFL.txt examples/NotoSansArabic-subset.ttf examples/NotoSansDevanagari-subset.ttf examples/Noto-OFL.txt assets/scribex.png assets/sRGB-v2-magic.icc assets/hyph-en-us.tex mix.exs .formatter.exs README.md COOKBOOK.md CHANGELOG.md LICENSE)
      ],
      deps: [
        {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
        {:ex_doc, "~> 0.40.5", only: :docs, runtime: false}
      ],
      docs: [
        main: "readme",
        assets: %{"assets" => "assets"},
        extras: [{"README.md", title: "Scribex"}, "COOKBOOK.md", "CHANGELOG.md", "LICENSE"],
        source_ref: System.get_env("SCRIBEX_SOURCE_REF", "v#{@version}")
      ]
    ]
  end

  def cli, do: [preferred_envs: [docs: :docs, "hex.publish": :docs]]
end
