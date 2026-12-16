defmodule Scribex.SVG.Path do
  @moduledoc false

  @number ~r/\A[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?/
  @arity %{"M" => 2, "L" => 2, "H" => 1, "V" => 1, "C" => 6, "S" => 4, "Q" => 4, "T" => 2}

  def number(value) do
    case numbers(value) do
      [n] -> n
      _ -> raise ArgumentError, "expected one SVG number"
    end
  end

  def numbers(value) do
    values = tokens(value, [], 16_384)
    unless Enum.all?(values, &is_number/1), do: raise(ArgumentError, "invalid SVG number list")
    values
  end

  def parse(data) do
    case tokens(data, [], 16_384) do
      [first | _] = input when first in ["M", "m"] ->
        commands(input, nil, {0, 0}, nil, nil, [])

      _ ->
        raise ArgumentError, "SVG path must start with M or m"
    end
  end

  defp tokens(<<c, rest::binary>>, acc, n) when c in [9, 10, 13, 32], do: tokens(rest, acc, n)
  defp tokens("", acc, _), do: Enum.reverse(acc)
  defp tokens(_, _, 0), do: raise(ArgumentError, "SVG exceeds 16384 tokens in one attribute")

  defp tokens(<<",", rest::binary>>, [prev | _] = acc, n) when is_number(prev) do
    read_number(String.trim_leading(rest), acc, n)
  end

  defp tokens(<<c, rest::binary>>, acc, n) when c in ?a..?z or c in ?A..?Z,
    do: tokens(rest, [<<c>> | acc], n - 1)

  defp tokens(input, acc, n), do: read_number(input, acc, n)

  defp read_number(input, acc, n) do
    with [raw] when byte_size(raw) <= 32 <- Regex.run(@number, input),
         {value, ""} when abs(value) <= 1_000_000 <- Float.parse(normalize(raw)) do
      size = byte_size(raw)
      tokens(binary_part(input, size, byte_size(input) - size), [value | acc], n - 1)
    else
      _ -> raise ArgumentError, "invalid or out-of-range SVG number"
    end
  end

  defp normalize("." <> tail), do: "0." <> tail
  defp normalize("-." <> tail), do: "-0." <> tail
  defp normalize("+." <> tail), do: "0." <> tail
  defp normalize(raw), do: Regex.replace(~r/\.(?=[eE]|$)/, raw, ".0")

  defp commands([], _, _, _, _, acc), do: Enum.reverse(acc)

  defp commands([z | rest], _, _, start, _, acc) when z in ["Z", "z"],
    do: commands(rest, nil, start, start, nil, [:close | acc])

  defp commands([cmd | rest], _, point, start, control, acc) when is_binary(cmd),
    do: segment(cmd, rest, point, start, control, acc)

  defp commands(values, cmd, point, start, control, acc),
    do: segment(cmd, values, point, start, control, acc)

  defp segment(nil, _, _, _, _, _), do: raise(ArgumentError, "missing SVG path command")

  defp segment(cmd, values, point, start, control, acc) do
    key = String.upcase(cmd)
    count = @arity[key] || raise ArgumentError, "unsupported SVG path command #{cmd}"
    {args, rest} = Enum.split(values, count)

    unless length(args) == count and Enum.all?(args, &is_number/1),
      do: raise(ArgumentError, "SVG path #{cmd} requires #{count} numbers")

    origin = if key == cmd, do: {0, 0}, else: point
    {operation, endpoint, next_control} = operation(key, args, origin, point, control)
    # Subsequent pairs after a moveto are implicit lineto commands.
    next =
      case cmd do
        "M" -> "L"
        "m" -> "l"
        _ -> cmd
      end

    start = if key == "M", do: endpoint, else: start
    commands(rest, next, endpoint, start, next_control, [operation | acc])
  end

  defp operation("M", [x, y], {a, b}, _, _), do: {{:move_to, x + a, y + b}, {x + a, y + b}, nil}
  defp operation("L", [x, y], {a, b}, _, _), do: line(x + a, y + b)
  defp operation("H", [x], {a, _}, {_, y}, _), do: line(x + a, y)
  defp operation("V", [y], {_, b}, {x, _}, _), do: line(x, y + b)

  defp operation("C", [u, v, s, t, x, y], {a, b}, _, _),
    do: cubic({u + a, v + b}, {s + a, t + b}, {x + a, y + b})

  defp operation("S", [s, t, x, y], {a, b}, p, prev),
    do: cubic(reflect(:cubic, p, prev), {s + a, t + b}, {x + a, y + b})

  defp operation("Q", [u, v, x, y], {a, b}, p, _),
    do: quadratic(p, {u + a, v + b}, {x + a, y + b})

  defp operation("T", [x, y], {a, b}, p, prev),
    do: quadratic(p, reflect(:quad, p, prev), {x + a, y + b})

  defp line(x, y), do: {{:line_to, x, y}, {x, y}, nil}
  defp reflect(type, {x, y}, {type, u, v}), do: {2 * x - u, 2 * y - v}
  defp reflect(_, p, _), do: p
  defp cubic({u, v}, {s, t}, {x, y}), do: {{:curve_to, u, v, s, t, x, y}, {x, y}, {:cubic, s, t}}

  # A quadratic's equivalent cubic controls lie two thirds of the way
  # from each endpoint to the original control.
  defp quadratic({a, b}, {u, v}, {x, y}) do
    {{:curve_to, (a + 2 * u) / 3, (b + 2 * v) / 3, (x + 2 * u) / 3, (y + 2 * v) / 3, x, y},
     {x, y}, {:quad, u, v}}
  end
end
