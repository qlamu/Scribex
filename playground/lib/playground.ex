# Treat the quoted expression as data. Never expand or
# evaluate it, including arguments to otherwise supported Scribex functions.
defmodule Playground do
  @moduledoc false
  @calls %{
    paragraph: 1,
    space: 1,
    add_page: 0,
    text: 3,
    line: 4,
    rect: 4,
    circle: 3,
    table: 2
  }
  @names ~w(Scribex new render debug size margin orientation title page_numbers
            a4 letter landscape portrait style heading body caption font
            times times_bold times_italic times_bold_italic courier courier_bold
            courier_oblique courier_bold_oblique helvetica helvetica_bold
            helvetica_oblique helvetica_bold_oblique leading align left center
            right justify width color character_spacing underline fill stroke
            line_width opacity padding header_fill header_font striped borders
            horizontal vertical all none border_color border_width auto flex)a
  @symbols Map.new(@names ++ Map.keys(@calls), &{Atom.to_string(&1), &1})

  def render(source, debug \\ false) when is_boolean(debug) do
    Process.flag(:max_heap_size, %{size: 2_000_000, kill: true, error_logger: false})

    unless is_binary(source) and byte_size(source) <= 8192 and String.valid?(source),
      do: raise(ArgumentError, "Enter up to 8192 bytes of UTF-8.")

    pdf = source |> parse() |> build(debug) |> Scribex.to_iodata()
    if IO.iodata_length(pdf) > 524_288, do: raise(ArgumentError, "PDF exceeds 512 KiB.")
    {:ok, pdf}
  rescue
    error in ArgumentError -> {:error, String.slice(error.message, 0, 400)}
  end

  defp symbol(name, _) do
    case Map.fetch(@symbols, name) do
      {:ok, atom} -> {:ok, atom}
      :error -> {:error, "unsupported playground name"}
    end
  end

  defp parse(source) do
    case Code.string_to_quoted(source, static_atoms_encoder: &symbol/2, emit_warnings: false) do
      {:ok, ast} ->
        pipeline(ast, [])

      {:error, {pos, reason, token}} ->
        message = if is_tuple(reason), do: elem(reason, 0), else: reason
        raise ArgumentError, "Line #{pos[:line]}: #{message}#{token}"
    end
  end

  defp pipeline(_, steps) when length(steps) > 65,
    do: raise(ArgumentError, "Use at most 64 steps between new and render.")

  defp pipeline({:|>, _, [left, right]}, steps), do: pipeline(left, [call(right) | steps])
  defp pipeline(first, steps), do: [call(first) | steps]

  defp call({{:., _, [{:__aliases__, _, [:Scribex]}, name]}, meta, args}) when is_list(args),
    do: {name, meta[:line], args}

  defp call(_), do: raise(ArgumentError, "Use one pipeline of Scribex calls.")

  defp build([{:new, _, _} = first | rest], debug) do
    case List.pop_at(rest, -1) do
      {{:render, _, []}, steps} -> Enum.reduce(steps, step(first, nil, debug), &step/2)
      _ -> raise ArgumentError, "End with |> Scribex.render()."
    end
  end

  defp build(_, _), do: raise(ArgumentError, "Start with Scribex.new().")

  defp step({name, line, args}, doc, debug \\ false) do
    args = Enum.map(args, &literal(&1, 0))

    cond do
      name == :new and is_nil(doc) ->
        opts = options(args, 0)
        page_size!(Keyword.get(opts, :size, :a4))

        opts =
          if debug and is_boolean(Keyword.get(opts, :debug, false)),
            do: Keyword.put(opts, :debug, true),
            else: opts

        Scribex.new(opts)

      is_map_key(@calls, name) ->
        arity = Map.fetch!(@calls, name)
        opts = options(args, arity)
        if name == :add_page, do: page_size!(Keyword.get(opts, :size, :a4))
        if name == :space and length(args) != 1, do: raise(ArgumentError, "Use space(points).")
        apply(Scribex, name, [doc | args])

      true ->
        raise ArgumentError, "Unexpected Scribex.#{name} call."
    end
  rescue
    error in ArgumentError ->
      reraise ArgumentError, [message: "Line #{line}: #{error.message}"], __STACKTRACE__

    _ ->
      reraise ArgumentError,
              [message: "Line #{line}: Check the arguments to Scribex.#{name}."],
              __STACKTRACE__
  end

  defp options(args, arity) do
    case length(args) - arity do
      0 ->
        []

      1 ->
        opts = List.last(args)
        unless Keyword.keyword?(opts), do: raise(ArgumentError, "Expected keyword options.")
        opts

      _ ->
        raise ArgumentError, "Expected #{arity} arguments before options."
    end
  end

  defp page_size!(size) when size in [:a4, :letter], do: :ok
  defp page_size!({w, h}) when is_number(w) and is_number(h) and w >= 72 and h >= 72, do: :ok
  defp page_size!(_), do: raise(ArgumentError, "Use :a4, :letter or sides of 72–2000 points.")

  defp literal(_, depth) when depth > 6, do: raise(ArgumentError, "Too many nested values.")
  defp literal(n, _) when is_number(n) and n >= 0 and n <= 2000, do: n
  defp literal(n, _) when is_number(n), do: raise(ArgumentError, "Use numbers from 0 to 2000.")
  defp literal(v, _) when is_atom(v) or is_binary(v), do: v
  defp literal(list, depth) when is_list(list), do: Enum.map(list, &literal(&1, depth + 1))
  defp literal({a, b}, depth), do: {literal(a, depth + 1), literal(b, depth + 1)}

  defp literal({:{}, _, [_, _, _] = values}, depth),
    do: values |> Enum.map(&literal(&1, depth + 1)) |> List.to_tuple()

  defp literal(_, _), do: raise(ArgumentError, "Use literal arguments without expressions.")
end
