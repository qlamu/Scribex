defmodule Scribex.Bidi do
  @moduledoc false

  # A single paragraph level, without explicit embeddings or isolates.
  # Resolve weak and neutral types before wrapping, then apply L1/L2 to
  # each line separately. https://www.unicode.org/reports/tr9/
  @pairs [{?(, ?)}, {?[, ?]}, {?{, ?}}, {?<, ?>}, {?«, ?»}, {?‹, ?›}]
  @mirrors Map.new(@pairs ++ Enum.map(@pairs, fn {l, r} -> {r, l} end))

  def direction!(direction) when direction in [:logical, :auto, :ltr, :rtl], do: direction
  def direction!(_), do: raise(ArgumentError, "direction must be :logical, :auto, :ltr or :rtl")

  def resolve(items, direction) do
    types =
      Enum.map(items, fn {<<cp::utf8, marks::binary>>, _} ->
        if marks != "" and String.contains?(marks, ["\u200C", "\u200D"]),
          do: raise(ArgumentError, "unsupported joining control in bidirectional text")

        type(cp)
      end)

    base =
      case direction do
        :auto -> Enum.find(types, :l, &(&1 in [:l, :r, :al]))
        :ltr -> :l
        :rtl -> :r
      end

    base = if base == :l, do: :l, else: :r

    levels =
      types
      |> numbers(base)
      |> brackets(items, base)
      |> neutrals(base)
      |> Enum.map(fn
        :r -> 1
        :l when base == :l -> 0
        _ -> 2
      end)

    {if(base == :l, do: 0, else: 1), Enum.zip(items, levels)}
  end

  def mirror(cp, 1), do: Map.get(@mirrors, cp, cp)
  def mirror(cp, _), do: cp

  defp type(cp) when cp in 0x202A..0x202E or cp in 0x2066..0x2069 or cp in [0x200C, 0x200D],
    do:
      raise(
        ArgumentError,
        "unsupported directional or joining control U+#{Integer.to_string(cp, 16)}"
      )

  defp type(cp) when cp in ?0..?9 or cp in 0x6F0..0x6F9, do: :en
  defp type(cp) when cp in 0x660..0x669 or cp in [0x66B, 0x66C], do: :an
  defp type(cp) when cp in [?-, ?+, ?−], do: :es
  defp type(cp) when cp in [?., ?,, ?:, ?/, ?،, 160, 0x202F], do: :cs
  defp type(cp) when cp in [?$, ?%, ?#, ?£, ?€, ?¥, ?₪, ?٪], do: :et
  defp type(cp) when cp in 0x5D0..0x5F4 or cp == 0x200F, do: :r
  defp type(cp) when cp in 0x621..0x64A or cp in 0x671..0x6D5 or cp in [0x61C, ?؛, ?؟], do: :al
  defp type(cp) when cp in ?a..?z or cp in ?A..?Z or cp == 0x200E, do: :l
  defp type(cp) when cp < 128, do: :neutral
  defp type(cp), do: if(Regex.match?(~r/\p{L}/u, <<cp::utf8>>), do: :l, else: :neutral)

  # W2-W7. Separators between like digits stay in the number, including
  # decimal fractions. European numbers after a Latin letter join its run.
  defp numbers(types, base) do
    {types, _} =
      Enum.map_reduce(types, base, fn
        t, _ when t in [:r, :l] -> {t, t}
        :al, _ -> {:r, :al}
        :en, :al -> {:an, :al}
        t, prev -> {t, prev}
      end)

    types =
      Enum.zip_with([[nil | types], types, Enum.drop(types, 1) ++ [nil]], fn
        [:en, s, :en] when s in [:es, :cs] -> :en
        [:an, :cs, :an] -> :an
        [_, t, _] -> t
      end)

    {types, _} =
      types
      |> currency()
      |> Enum.reverse()
      |> currency()
      |> Enum.reverse()
      |> Enum.map_reduce(base, fn
        t, _ when t in [:r, :l] -> {t, t}
        :en, :l -> {:l, :l}
        t, prev when t in [:cs, :es, :et] -> {:neutral, prev}
        t, prev -> {t, prev}
      end)

    types
  end

  defp currency(types) do
    Enum.scan(types, nil, fn
      :et, :en -> :en
      t, _ -> t
    end)
  end

  # N0 for common bracket pairs. Save the last index of a strong
  # character of each direction, so a closing bracket costs O(1).
  defp brackets(types, items, base) do
    initial = {[], base, %{l: -1, r: -1}, %{}}

    {_, _, _, resolved} =
      Enum.zip(items, types)
      |> Enum.with_index()
      |> Enum.reduce(initial, &bracket(&1, &2, base))

    Enum.with_index(types, fn t, i -> Map.get(resolved, i, t) end)
  end

  defp bracket({{{<<cp::utf8, _::binary>>, _}, type}, i}, {stack, prev, last, acc} = state, base) do
    cond do
      type != :neutral ->
        dir = strong(type)
        {stack, dir, Map.put(last, dir, i), acc}

      cp in [?(, ?[, ?{] and length(stack) < 63 ->
        {[{mirror(cp, 1), i, prev} | stack], prev, last, acc}

      match?([{^cp, _, _} | _], stack) ->
        [{_, j, before} | tail] = stack

        if max(last.l, last.r) > j do
          dir = if last[base] > j, do: base, else: before
          {tail, dir, Map.put(last, dir, i), acc |> Map.put(j, dir) |> Map.put(i, dir)}
        else
          {tail, prev, last, acc}
        end

      true ->
        state
    end
  end

  defp strong(:l), do: :l
  defp strong(_), do: :r

  defp neutrals(types, base) do
    right =
      types
      |> Enum.reverse()
      |> Enum.scan(base, fn
        :neutral, next -> next
        type, _ -> strong(type)
      end)

    {types, _} =
      Enum.zip(types, Enum.reverse(right))
      |> Enum.map_reduce(base, fn
        {:neutral, next}, prev -> {if(prev == next, do: prev, else: base), prev}
        {type, _}, _ -> {type, strong(type)}
      end)

    types
  end

  def reorder(line, base) do
    line
    |> Enum.reverse()
    |> reset_spaces(base, [])
    |> reverse_runs(2)
    |> reverse_runs(1)
  end

  defp reset_spaces([{cp, {_, glyphs}, w} | rest], base, acc) when cp in [32, :gap],
    do: reset_spaces(rest, base, [{cp, {base, glyphs}, w} | acc])

  defp reset_spaces(body, _, acc), do: Enum.reverse(body, acc)

  defp reverse_runs(line, threshold) do
    reverse? = fn {_, {level, _}, _} -> level >= threshold end

    line
    |> Enum.chunk_by(reverse?)
    |> Enum.flat_map(fn [head | _] = run ->
      if reverse?.(head), do: Enum.reverse(run), else: run
    end)
  end
end
