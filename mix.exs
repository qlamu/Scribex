defmodule Scribex.MixProject do
  use Mix.Project

  @version "1.6.0"
  @source_url "https://github.com/qlamu/Scribex"

  def project do
    [
      app: :scribex,
      version: @version,
      elixir: "~> 1.15",
      name: "Scribex",
      description:
        "Generate PDF 1.4 documents in pure Elixir with flowing text, tables, graphics and streaming output.",
      source_url: @source_url,
      package: [
        licenses: ["MIT"],
        links: %{
          "GitHub" => @source_url,
          "Changelog" => "https://hexdocs.pm/scribex/changelog.html"
        },
        files:
          ~w(lib/**/*.ex examples/*.exs examples/DejaVuSans-subset.ttf examples/DejaVuSans-LICENSE.txt assets/scribex.png mix.exs .formatter.exs README.md CHANGELOG.md LICENSE)
      ],
      deps: [{:ex_doc, "~> 0.38.0", only: :docs, runtime: false}],
      docs: [
        main: "readme",
        assets: %{"assets" => "assets"},
        extras: [{"README.md", title: "Scribex"}, "CHANGELOG.md", "LICENSE"],
        source_ref: System.get_env("SCRIBEX_SOURCE_REF", "v#{@version}")
      ]
    ]
  end

  def cli, do: [preferred_envs: [docs: :docs, "hex.publish": :docs]]
end
