%{
  configs: [
    %{
      name: "default",
      strict: true,
      files: %{
        included: [
          "mix.exs",
          "lib/",
          "test/",
          "examples/",
          "bench/",
          "playground/",
          "website/wasm/*.exs",
          "website/wasm/config/",
          "website/wasm/lib/"
        ]
      },
      checks: %{
        extra: [
          # Enforce specs on the stable 1.x API, including barcode encoders.
          {Credo.Check.Readability.Specs,
           files: %{included: ~w(lib/scribex.ex lib/scribex/code128.ex lib/scribex/qr_code.ex)}},
          {Credo.Check.Warning.UnsafeToAtom, []},
          {Credo.Check.Design.SkipTestWithoutComment, []},
          # Leave one-off references to nested helpers fully qualified.
          {Credo.Check.Design.AliasUsage, if_nested_deeper_than: 2, if_called_more_often_than: 1},
          # Binary format guards and nested layout callbacks need room for validation.
          {Credo.Check.Refactor.CyclomaticComplexity, max_complexity: 15},
          {Credo.Check.Refactor.Nesting, max_nesting: 4}
        ]
      }
    }
  ]
}
