defmodule Scribex.Code128 do
  @moduledoc """
  Code 128 for nonempty ASCII binaries (bytes 0..127). The encoder selects
  between sets A, B and C, including one-character shifts, to minimize width.
  Input bytes are literal data. This API does not interpret GS1/FNC markers.
  """
  alias Scribex.Layout

  @enforce_keys [:codewords, :modules]
  defstruct [:codewords, :modules]
  @typedoc "Encoded codewords and the total width including quiet zones."
  @type t :: %__MODULE__{codewords: [0..106], modules: pos_integer()}
  @quiet 10

  # ISO/IEC 15417, Table 1. Widths alternate bar/space starting with a bar.
  @patterns ~w(
    212222 222122 222221 121223 121322 131222 122213 122312 132212 221213
    221312 231212 112232 122132 122231 113222 123122 123221 223211 221132
    221231 213212 223112 312131 311222 321122 321221 312212 322112 322211
    212123 212321 232121 111323 131123 131321 112313 132113 132311 211313
    231113 231311 112133 112331 132131 113123 113321 133121 313121 211331
    231131 213113 213311 213131 311123 311321 331121 312113 312311 332111
    314111 221411 431111 111224 111422 121124 121421 141122 141221 112214
    112412 122114 122411 142112 142211 241211 221114 413111 241112 134111
    111242 121142 121241 114212 124112 124211 411212 421112 421211 212141
    214121 412121 111143 111341 131141 114113 114311 411113 411311 113141
    114131 311141 411131 211412 211214 211232 2331112
  ) |> List.to_tuple()

  @doc """
  Return the codewords and total width in modules, including both ten-module
  quiet zones. Reuse the result with `Scribex.code128/5`.

      iex> Scribex.Code128.encode!("AIM").modules
      88
  """
  @spec encode!(binary()) :: t()
  def encode!(data) when is_binary(data) and byte_size(data) > 0 do
    empty = %{a: {0, []}, b: {0, []}, c: {0, []}}

    {plans, _} =
      Enum.reduce((byte_size(data) - 1)..0//-1, {empty, empty}, fn i, {next, after_pair} ->
        byte = :binary.at(data, i)

        if byte > 127,
          do: raise(ArgumentError, "Code 128 expects ASCII; invalid byte at offset #{i}")

        # For each possible current set, retain the shortest valid suffix.
        # A/B advance one byte, C advances two ASCII digits.
        a = if byte <= 95, do: rem(byte + 64, 96)
        b = if byte >= 32, do: byte - 32
        c = pair(data, i, byte)
        direct_a = prepend(a, next.a)
        direct_b = prepend(b, next.b)
        direct_c = prepend(c, after_pair.c)

        from_a =
          shortest([
            direct_a,
            prepend(98, prepend(b, next.a)),
            prepend(100, direct_b),
            prepend(99, direct_c)
          ])

        from_b =
          shortest([
            direct_b,
            prepend(98, prepend(a, next.b)),
            prepend(101, direct_a),
            prepend(99, direct_c)
          ])

        from_c = shortest([direct_c, prepend(100, direct_b), prepend(101, direct_a)])
        {%{a: from_a, b: from_b, c: from_c}, next}
      end)

    {_, [start | payload] = words} =
      shortest([prepend(104, plans.b), prepend(103, plans.a), prepend(105, plans.c)])

    checksum =
      payload
      |> Enum.with_index(1)
      |> Enum.reduce(start, fn {word, i}, sum -> sum + i * word end)
      |> rem(103)

    codewords = words ++ [checksum, 106]
    %__MODULE__{codewords: codewords, modules: 2 * @quiet + 11 * (length(codewords) - 1) + 13}
  end

  def encode!(_), do: raise(ArgumentError, "Code 128 expects a nonempty ASCII binary")

  defp pair(data, i, first) when first in ?0..?9 and i + 1 < byte_size(data) do
    second = :binary.at(data, i + 1)
    if second in ?0..?9, do: (first - ?0) * 10 + second - ?0
  end

  defp pair(_, _, _), do: nil

  defp prepend(nil, _), do: nil
  defp prepend(_, nil), do: nil
  defp prepend(word, {cost, words}), do: {cost + 1, [word | words]}
  defp shortest(plans), do: plans |> Enum.reject(&is_nil/1) |> Enum.min_by(&elem(&1, 0))

  @doc false
  @spec draw(Scribex.t(), number(), number(), t(), keyword()) :: Scribex.t()
  def draw(doc, x, y, %__MODULE__{} = symbol, opts) do
    opts = Keyword.validate!(opts, module_width: 1.2, height: 40)
    unit = Layout.positive!(opts[:module_width], :module_width)
    height = Layout.positive!(opts[:height], :height)

    {rectangles, _} =
      Enum.map_reduce(symbol.codewords, @quiet, fn word, pos ->
        bars(elem(@patterns, word), pos)
      end)

    # Work in integer module coordinates and scale the whole symbol once.
    Layout.op(doc, [
      "q ",
      Layout.number(unit),
      " 0 0 ",
      Layout.number(height),
      " ",
      Layout.number(x),
      " ",
      Layout.number(doc.height - y - height),
      " cm\n1 g 0 0 ",
      Integer.to_string(symbol.modules),
      " 1 re f\n0 g\n",
      rectangles,
      "f Q\n"
    ])
  end

  defp bars(<<bar, space, rest::binary>>, x) do
    {tail, stop} = bars(rest, x + (bar - ?0) + (space - ?0))
    {[rectangle(x, bar - ?0) | tail], stop}
  end

  defp bars(<<bar>>, x), do: {[rectangle(x, bar - ?0)], x + (bar - ?0)}
  defp bars(<<>>, x), do: {[], x}
  defp rectangle(x, width), do: [Integer.to_string(x), " 0 ", Integer.to_string(width), " 1 re\n"]
end
