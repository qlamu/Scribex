defmodule Scribex.Theme do
  @moduledoc false
  alias Scribex.Layout

  @keys [
    :font,
    :size,
    :leading,
    :color,
    :align,
    :direction,
    :hyphenation | Scribex.Typography.keys()
  ]
  @presets %{
    heading: [font: :helvetica_bold, size: 22],
    body: [font: :helvetica, size: 11],
    caption: [font: :helvetica, size: 9, color: "#526473"]
  }
  @default %{colors: %{}, spacing: %{}, styles: @presets}

  def keys, do: @keys
  def new([]), do: @default

  def new(opts) do
    opts = keywords!(opts, "theme") |> Keyword.validate!(colors: [], spacing: [], styles: [])
    colors = named!(opts[:colors], :colors)
    spacing = named!(opts[:spacing], :spacing)
    styles = Map.merge(@presets, named!(opts[:styles], :styles))

    Enum.each(colors, fn {_, color} -> Layout.color(color) end)

    Enum.each(spacing, fn {name, n} ->
      unless is_number(n) and n >= 0,
        do: raise(ArgumentError, "theme spacing #{inspect(name)} must be nonnegative points")
    end)

    theme = %{colors: colors, spacing: spacing, styles: styles}

    resolved =
      Enum.reduce(Map.keys(styles), %{}, fn name, acc ->
        {_, acc} = resolve(theme, name, acc, [])
        acc
      end)

    %{theme | styles: resolved}
  end

  defp keywords!(opts, label) do
    unless Keyword.keyword?(opts) and length(opts) == map_size(Map.new(opts)),
      do: raise(ArgumentError, "#{label} must be a keyword list with unique keys")

    opts
  end

  defp named!(opts, section) do
    for {name, value} <- keywords!(opts, "theme #{section}"), into: %{} do
      if name in [nil, true, false],
        do: raise(ArgumentError, "invalid #{section} name #{inspect(name)}")

      {name, value}
    end
  end

  # Memoize the flattened options, leaving font lookup until after register_font/4.
  defp resolve(theme, name, cache, path) do
    case cache do
      %{^name => :visiting} ->
        chain = Enum.reverse([name | path]) |> Enum.map_join(" -> ", &inspect/1)
        raise ArgumentError, "text style inheritance cycle: #{chain}"

      %{^name => style} ->
        {style, cache}

      _ ->
        opts =
          fetch!(theme.styles, name, "text style")
          |> keywords!("style #{inspect(name)}")
          |> Keyword.validate!([:extends | @keys])

        {base, cache} =
          case Keyword.fetch(opts, :extends) do
            :error ->
              {[], cache}

            {:ok, parent} ->
              resolve(theme, parent, Map.put(cache, name, :visiting), [name | path])
          end

        local = for {key, value} <- opts, key != :extends, do: {key, property(theme, key, value)}

        style = Keyword.merge(base, local)
        {style, Map.put(cache, name, style)}
    end
  end

  defp property(theme, :color, value) do
    color = color(theme, value)
    Layout.color(color)
    color
  end

  defp property(theme, :leading, value), do: Layout.positive!(points(theme, value), :leading)
  defp property(_, :hyphenation, value), do: Scribex.Hyphenation.language!(value)
  defp property(_, :direction, value), do: Scribex.Bidi.direction!(value)
  defp property(_, :size, value), do: Layout.positive!(value, :size)
  defp property(_, _, value), do: value

  def options(theme, opts, keys \\ @keys) do
    case Keyword.fetch(opts, :style) do
      :error ->
        opts

      {:ok, name} ->
        defaults = fetch!(theme.styles, name, "text style")
        Keyword.merge(Keyword.take(defaults, keys), Keyword.delete(opts, :style))
    end
  end

  def points(theme, name) when is_atom(name), do: fetch!(theme.spacing, name, "spacing")
  def points(_, value), do: value

  def color(theme, name) when is_atom(name), do: fetch!(theme.colors, name, "color")
  def color(_, value), do: value

  def ink(theme, value), do: Layout.color(color(theme, value))

  defp fetch!(map, name, kind) do
    case Map.fetch(map, name) do
      {:ok, value} -> value
      :error -> raise ArgumentError, "unknown theme #{kind} #{inspect(name)}"
    end
  end
end
