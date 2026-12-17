defmodule Scribex.SVG.XML do
  @moduledoc false

  # Only the XML syntax needed by the supported SVG elements. Names remain
  # binaries. There is no DTD, entity expansion or resource resolution.
  @max_bytes 256 * 1024
  @declaration ~r/\A<\?xml\s+version=(?:"1\.0"|'1\.0')(?:\s+encoding=(?:"UTF-8"|'UTF-8'))?\s*\?>/i
  @name ~r/\A[a-zA-Z][a-zA-Z0-9-]*/
  @attribute ~r/\A([a-zA-Z][a-zA-Z0-9-]*)\s*=\s*("[^"<&]*"|'[^'<&]*')/

  def parse(bytes) when is_binary(bytes) and byte_size(bytes) <= @max_bytes do
    unless String.valid?(bytes) and not Regex.match?(~r/[\x00-\x08\x0B\x0C\x0E-\x1F]/, bytes),
      do: raise(ArgumentError, "invalid SVG character or encoding")

    body = bytes |> String.trim_leading(<<239, 187, 191>>) |> strip_declaration() |> skip()
    {root, rest, _} = element(body, 1, 1024)
    unless skip(rest) == "", do: raise(ArgumentError, "unexpected data after SVG root")
    root
  end

  def parse(_), do: raise(ArgumentError, "expected SVG bytes up to 256 KiB")

  defp strip_declaration(bytes) do
    case Regex.run(@declaration, bytes) do
      [header] -> drop(bytes, header)
      nil -> bytes
    end
  end

  defp skip(<<"<!--", rest::binary>>) do
    case :binary.split(rest, "--") do
      [_, <<">", tail::binary>>] -> skip(tail)
      _ -> raise ArgumentError, "invalid SVG comment"
    end
  end

  defp skip(<<c, rest::binary>>) when c in [9, 10, 13, 32], do: skip(rest)
  defp skip(rest), do: rest

  defp element(_, depth, _) when depth > 12, do: raise(ArgumentError, "SVG exceeds 12 levels")
  defp element(_, _, 0), do: raise(ArgumentError, "SVG exceeds 1024 elements")

  defp element(<<"<", rest::binary>>, depth, remaining) do
    case Regex.run(@name, rest) do
      [name] ->
        {attrs, tail} = attributes(drop(rest, name), %{})

        case tail do
          <<"/>", more::binary>> -> {{name, attrs, []}, more, remaining - 1}
          <<">", more::binary>> -> children(more, name, attrs, depth, remaining - 1, [])
        end

      nil ->
        raise ArgumentError, "invalid SVG tag or unsupported declaration"
    end
  end

  defp element(_, _, _), do: raise(ArgumentError, "expected an SVG element")

  defp attributes(<<"/>", _::binary>> = rest, attrs), do: {attrs, rest}
  defp attributes(<<">", _::binary>> = rest, attrs), do: {attrs, rest}

  defp attributes(<<c, _::binary>> = rest, attrs) when c in [9, 10, 13, 32] do
    tail = whitespace(rest)

    case Regex.run(@attribute, tail) do
      [match, name, quoted] ->
        if Map.has_key?(attrs, name), do: raise(ArgumentError, "duplicate SVG attribute #{name}")
        if map_size(attrs) >= 32, do: raise(ArgumentError, "too many SVG attributes")
        value = binary_part(quoted, 1, byte_size(quoted) - 2)
        attributes(drop(tail, match), Map.put(attrs, name, value))

      nil ->
        attributes(tail, attrs)
    end
  end

  defp attributes(_, _), do: raise(ArgumentError, "invalid SVG attribute or tag ending")

  defp children(input, name, attrs, depth, remaining, acc) do
    case skip(input) do
      <<"</", rest::binary>> ->
        size = byte_size(name)

        with <<^name::binary-size(^size), tail::binary>> <- rest,
             <<">", more::binary>> <- whitespace(tail) do
          {{name, attrs, Enum.reverse(acc)}, more, remaining}
        else
          _ -> raise ArgumentError, "expected SVG closing tag </#{name}>"
        end

      body ->
        {child, tail, remaining} = element(body, depth + 1, remaining)
        children(tail, name, attrs, depth, remaining, [child | acc])
    end
  end

  defp whitespace(<<c, tail::binary>>) when c in [9, 10, 13, 32], do: whitespace(tail)
  defp whitespace(rest), do: rest

  defp drop(bytes, prefix),
    do: binary_part(bytes, byte_size(prefix), byte_size(bytes) - byte_size(prefix))
end
