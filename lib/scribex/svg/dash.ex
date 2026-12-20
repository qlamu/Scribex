defmodule Scribex.SVG.Dash do
  @moduledoc false
  alias Scribex.Layout
  alias Scribex.SVG.Path

  # A root pattern can be inherited by every shape. Bound its expansion and
  # format it once. Keep the period and offset at Layout.number/1 precision.
  @max_lengths 64
  @precision 100_000

  def parse(value) do
    case String.trim(value) do
      "none" -> nil
      list -> pattern(list)
    end
  end

  defp pattern(list) do
    parts = String.split(list, ~r/\s*,\s*|\s+/, parts: @max_lengths + 1)

    if length(parts) > @max_lengths,
      do: raise(ArgumentError, "SVG stroke-dasharray exceeds #{@max_lengths} lengths")

    lengths = Enum.map(parts, &length!/1)

    case Enum.sum(lengths) do
      0 ->
        nil

      period ->
        values = Enum.map_intersperse(lengths, " ", &format/1)

        if rem(length(lengths), 2) == 1,
          do: {[values, " ", values], period * 2},
          else: {values, period}
    end
  end

  defp length!(value) do
    n = Path.number(value)
    units = round(n * @precision)

    if n < 0 or (n > 0 and units == 0),
      do:
        raise(
          ArgumentError,
          "SVG stroke-dasharray lengths must be zero or round to a positive number"
        )

    units
  end

  def offset(value), do: round(Path.number(value) * @precision)

  def command(nil, _), do: []

  def command({values, period}, offset),
    do: ["[", values, "] ", format(Integer.mod(offset, period)), " d "]

  defp format(units), do: Layout.number(units / @precision)
end
