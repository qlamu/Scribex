defmodule Scribex.PublicAPITest do
  use ExUnit.Case, async: true

  doctest Scribex
  doctest Scribex.Code128
  doctest Scribex.QRCode

  # 1.0 compatibility floor. New functions and optional arguments can be added.
  @public %{
    Scribex => [
      new: 0..1,
      add_page: 1..2,
      page_size: 1,
      register_font: 3..4,
      content_width: 1,
      remaining_height: 1,
      ensure_space: 2,
      space: 2,
      columns: 3..4,
      next_column: 1,
      keep_together: 2,
      flow_block: 3,
      paragraph: 2..3,
      measure: 2..3,
      measure_paragraph: 2..3,
      table: 3..4,
      text: 4..5,
      bookmark: 2..3,
      destination: 2,
      register_component: 4,
      component: 4..5,
      transform: 2..3,
      clip: 3,
      line: 5..6,
      rect: 5..6,
      rounded_rect: 6..7,
      circle: 4..5,
      ellipse: 5..6,
      polygon: 2..3,
      path: 2..3,
      image: 5,
      code128: 4..5,
      qr_code: 4..5,
      render: 1,
      to_iodata: 1,
      write!: 2,
      write_stream!: 2..3
    ],
    Scribex.Code128 => [encode!: 1],
    Scribex.QRCode => [encode!: 1..2]
  }

  test "the 1.0 API remains documented and callable at its original arities" do
    for {module, functions} <- @public do
      Code.ensure_loaded!(module)
      {:docs_v1, _, _, _, %{"en" => _}, _, docs} = Code.fetch_docs(module)
      {:ok, specs} = Code.Typespec.fetch_specs(module)

      documented =
        for {{:function, name, arity}, _, _, doc, metadata} <- docs,
            doc != :hidden,
            reduce: MapSet.new() do
          acc ->
            assert %{"en" => _} = doc

            assert List.keymember?(specs, {name, arity}, 0),
                   "missing spec for #{inspect(module)}.#{name}/#{arity}"

            first = arity - Map.get(metadata, :defaults, 0)
            Enum.reduce(first..arity, acc, &MapSet.put(&2, {name, &1}))
        end

      for {name, arities} <- functions,
          arity <- if(is_integer(arities), do: [arities], else: arities) do
        assert {name, arity} in documented
        assert function_exported?(module, name, arity)
      end
    end
  end
end
