defmodule ScribexPlayground.MixProject do
  use Mix.Project

  def project do
    [
      app: :scribex_playground,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: ["lib", Path.expand("../../playground/lib", __DIR__)],
      deps: [
        {:popcorn, "1.0.2"},
        {:scribex, path: "../.."}
      ]
    ]
  end

  def application, do: [mod: {ScribexPlayground, []}]
end
