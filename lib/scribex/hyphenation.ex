defmodule Scribex.Hyphenation do
  @moduledoc false
  alias Scribex.Font

  # Compile the licensed hyph-utf8 file into a prefix tree and a small set of
  # exceptions. Only read data from this bundled file, never execute TeX.
  @external_resource Path.expand("../../assets/hyph-en-us.tex", __DIR__)
  source = @external_resource |> File.read!() |> String.replace(~r/%[^\n]*/, "")

  [_, patterns, exceptions] =
    Regex.run(~r/\\patterns\{([^}]+)\}\s*\\hyphenation\{([^}]+)\}/, source)

  @patterns Enum.reduce(String.split(patterns), %{}, fn pattern, trie ->
              {letters, weights} =
                Enum.reduce(String.to_charlist(pattern), {[], []}, fn
                  digit, {letters, weights} when digit in ?0..?9 ->
                    {letters, [{length(letters), digit - ?0} | weights]}

                  letter, {letters, weights} ->
                    {[letter | letters], weights}
                end)

              path = Enum.map(Enum.reverse(letters), &Access.key(&1, %{}))
              put_in(trie, path ++ [:weights], weights)
            end)

  @exceptions Map.new(String.split(exceptions), fn exception ->
                parts = String.split(exception, "-")
                offsets = parts |> Enum.drop(-1) |> Enum.map(&byte_size/1) |> Enum.scan(&+/2)
                {Enum.join(parts), offsets}
              end)

  def language!(false), do: false

  def language!(language) when is_binary(language) and byte_size(language) in [2, 5] do
    if String.downcase(language, :ascii) in ["en", "en-us"], do: "en-US", else: invalid!()
  end

  def language!(_), do: invalid!()
  defp invalid!, do: raise(ArgumentError, ~s(hyphenation must be false, "en" or "en-US"))

  def mark(units, "en-US") do
    units
    |> Enum.chunk_by(fn {cp, _, _} -> cp == 32 end)
    |> Enum.flat_map(&token/1)
  end

  # Only whole ASCII words with optional surrounding punctuation qualify.
  # Each byte indexes one layout unit, even across a change of inline style.
  defp token(units) when length(units) in 5..72 do
    text = for unit <- units, into: "", do: <<ascii(unit)>>

    case Regex.run(~r/\A["'(\[]*([A-Za-z]{5,64})[.,!?;:"')\]]*\z/, text, return: :index) do
      [_, {start, len}] ->
        word = text |> binary_part(start, len) |> String.downcase(:ascii)
        insert(units, -start, positions(word))

      nil ->
        units
    end
  end

  defp token(units), do: units
  defp ascii({cp, {_, [_, _ | _]}, _}) when cp < 128, do: 0
  defp ascii({cp, _, _}) when cp in [0x2018, 0x2019, 0x201C, 0x201D], do: ?"
  defp ascii({cp, _, _}) when cp < 128, do: cp
  defp ascii(_), do: 0

  # Liang patterns overlap. The largest weight at a boundary wins, and an
  # odd winner permits a break. Keep at least two letters left and three right.
  defp positions(word) do
    Map.get_lazy(@exceptions, word, fn ->
      weights = scan(~c"." ++ String.to_charlist(word) ++ ~c".", -1, %{})
      for i <- 2..(byte_size(word) - 3), rem(Map.get(weights, i, 0), 2) == 1, do: i
    end)
  end

  defp scan([], _, weights), do: weights

  defp scan([_ | tail] = input, index, weights) do
    scan(tail, index + 1, match(input, @patterns, index, weights))
  end

  defp match([letter | rest], trie, index, weights) when is_map_key(trie, letter) do
    node = Map.fetch!(trie, letter)

    weights =
      Enum.reduce(Map.get(node, :weights, []), weights, fn {offset, score}, acc ->
        Map.update(acc, index + offset, score, &max(&1, score))
      end)

    match(rest, node, index, weights)
  end

  defp match(_, _, _, weights), do: weights

  defp insert(units, _, []), do: units

  defp insert(units, offset, [position | rest]) do
    {left, right} = Enum.split(units, position - offset)
    left ++ [:hyphen | insert(right, position, rest)]
  end

  # Match the preceding letter's face, script size, link and bidi level.
  def hyphen({_, {level, [glyph]}, _}) do
    case hyphen(glyph) do
      nil -> nil
      {_, _, width} = mark -> {?-, {level, [mark]}, width}
    end
  end

  def hyphen({_, {style, _, _}, _}), do: Font.hyphen(style)
end
