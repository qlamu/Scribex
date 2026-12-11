defmodule Scribex.InlineText do
  @moduledoc false
  alias Scribex.Font

  # Resolve styles once per span. Read graphemes across the joined text so a
  # boundary inside CRLF or a decomposed character cannot change its meaning.
  def logical_lines(spans, style_for) do
    {texts, ranges} =
      spans
      |> Enum.map(fn span ->
        {text, opts} = span!(span)
        unless String.valid?(text), do: raise(ArgumentError, "text must be valid UTF-8")
        {text, {byte_size(text), style_for.(opts)}}
      end)
      |> Enum.unzip()

    ranges = Enum.reject(ranges, fn {bytes, _} -> bytes == 0 end)

    {IO.iodata_to_binary(texts), ranges}
    |> Stream.unfold(&next_grapheme/1)
    |> Stream.chunk_while([], &collect/2, fn reversed ->
      {:cont, {Enum.reverse(reversed), :end}, []}
    end)
  end

  def uri!(uri) when is_binary(uri) do
    case URI.new(uri) do
      {:ok, %URI{scheme: scheme, host: host}}
      when scheme in ["http", "https"] and host in [nil, ""] ->
        raise ArgumentError, "HTTP links need a host"

      {:ok, %URI{scheme: scheme}} when is_binary(scheme) ->
        uri

      _ ->
        raise ArgumentError, "link must be an absolute URI"
    end
  end

  def uri!(_), do: raise(ArgumentError, "link must be an absolute URI")

  defp span!(text) when is_binary(text), do: {text, []}

  defp span!({text, opts}) when is_binary(text) and is_list(opts) do
    unless Keyword.keyword?(opts), do: raise(ArgumentError, "span styles must be a keyword list")
    {text, Keyword.validate!(opts, [:font, :color, :link])}
  end

  defp span!(_), do: raise(ArgumentError, "expected a string or {text, style_options} span")

  defp next_grapheme({<<>>, _}), do: nil

  defp next_grapheme({text, [{_, style} | _] = ranges}) do
    {grapheme, rest} = String.next_grapheme(text)
    {{grapheme, style}, {rest, consume(ranges, byte_size(grapheme))}}
  end

  defp consume([{size, style} | rest], bytes) when bytes < size,
    do: [{size - bytes, style} | rest]

  defp consume([{size, _} | rest], size), do: rest
  defp consume([{size, _} | rest], bytes), do: consume(rest, bytes - size)

  defp collect({break, _}, reversed) when break in ["\r\n", "\r", "\n", "\f"] do
    ending = if break == "\f", do: :page, else: :line
    {:cont, {Enum.reverse(reversed), ending}, []}
  end

  defp collect({grapheme, style}, reversed) do
    text = if grapheme == "\t", do: "    ", else: String.normalize(grapheme, :nfc)

    # Keep the code point and advance in the same positions as a plain glyph
    # so both inputs use the same word wrapping and alignment.
    reversed =
      Enum.reduce(Font.glyphs(text, style.font), reversed, fn {cp, id, width}, acc ->
        [{cp, {style, id}, width} | acc]
      end)

    {:cont, reversed}
  end
end
