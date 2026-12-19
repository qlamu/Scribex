defmodule Scribex.Multipart do
  @moduledoc """
  Stream a PDF to object storage through application-supplied multipart callbacks.

  The storage client stays in your application. Scribex groups the iodata from
  `Scribex.stream_to/4` into binary parts, uploads one at a time and retains
  their receipts for completion. Allow memory for the current PDF chunk, a
  part being assembled and the receipts. Use compact receipts such as ETags.
  """

  @typep result :: {:ok, term()} | {:error, term()}
  @typep option ::
           {:start, (-> result())}
           | {:upload_part, (term(), pos_integer(), binary() -> result())}
           | {:complete, (term(), [{pos_integer(), term()}] -> result())}
           | {:abort, (term() -> :ok | {:error, term()})}
           | {:part_size, pos_integer()}

  @doc """
  Start, fill and complete one multipart upload. Pass document options as
  for `Scribex.new/1` and return the document from the builder.

  Supply these callbacks in the first keyword list. All run synchronously.

    * `:start` takes no arguments and returns `{:ok, upload}`.
    * `:upload_part` takes the upload, a part number starting at 1 and a
      binary. Return `{:ok, receipt}`.
    * `:complete` takes the upload and ordered `{number, receipt}` pairs.
      Its `{:ok, result}` is returned to the caller.
    * `:abort` takes the upload and returns `:ok` or `{:error, reason}`.
    * `:part_size` defaults to 8 MiB in bytes. Only the last part can be
      shorter. Choose a size that respects your provider's limits.

  The first three callbacks may return `{:error, reason}` to stop. After a
  successful start, failures trigger one abort attempt. If that also returns
  an error, the result is `{:error, {:abort_failed, reason, abort_reason}}`.
  Exceptions propagate after best-effort cleanup. Configure storage lifecycle
  rules for uploads left by process termination or failed cleanup.

      iex> storage = [
      ...>   start: fn -> {:ok, :upload} end,
      ...>   upload_part: fn :upload, _, bytes -> {:ok, byte_size(bytes)} end,
      ...>   complete: fn :upload, parts -> {:ok, length(parts)} end,
      ...>   abort: fn :upload -> :ok end
      ...> ]
      iex> Scribex.Multipart.upload(storage, fn doc -> Scribex.paragraph(doc, "Hello") end)
      {:ok, 1}
  """
  @spec upload([option()], keyword(), (Scribex.t() -> Scribex.t())) :: result()
  def upload(storage, opts \\ [], build) when is_function(build, 1) do
    config = validate!(storage)
    doc = Scribex.new(opts)

    with {:ok, upload} <- result!(config.start.(), :start) do
      run(config, upload, doc, build)
    end
  end

  defp validate!(storage) do
    unless Keyword.keyword?(storage),
      do: raise(ArgumentError, "expected multipart keyword options")

    config =
      Keyword.validate!(storage, [
        :start,
        :upload_part,
        :complete,
        :abort,
        part_size: 8 * 1024 * 1024
      ])
      |> Map.new()

    for {name, arity} <- [start: 0, upload_part: 3, complete: 2, abort: 1] do
      unless is_function(config[name], arity),
        do: raise(ArgumentError, "expected multipart #{name} callback of arity #{arity}")
    end

    unless is_integer(config.part_size) and config.part_size > 0,
      do: raise(ArgumentError, "multipart part_size must be a positive byte count")

    config
  end

  defp run(config, upload, doc, build) do
    state = %{buffer: [], size: 0, number: 1, parts: [], upload: upload, config: config}

    try do
      case Scribex.Writer.stream_to(state, &chunk/2, doc, build) do
        {:ok, state} -> complete(state)
        {:error, reason, _} -> {:error, reason}
      end
    catch
      kind, reason ->
        abort(config, upload)
        :erlang.raise(kind, reason, __STACKTRACE__)
    else
      {:ok, _} = success ->
        success

      {:error, reason} = error ->
        case abort(config, upload) do
          :ok -> error
          {:error, failure} -> {:error, {:abort_failed, reason, failure}}
        end
    end
  end

  defp abort(config, upload) do
    case config.abort.(upload) do
      :ok -> :ok
      {:error, _} = error -> error
      _ -> {:error, :invalid_abort_result}
    end
  catch
    kind, reason -> {:error, {kind, reason}}
  end

  defp result!({status, _} = result, _) when status in [:ok, :error], do: result

  defp result!(_, name),
    do: raise(ArgumentError, "multipart #{name} must return {:ok, value} or {:error, reason}")

  defp chunk(state, data) do
    consume(state, :erlang.iolist_to_iovec(data))
  end

  defp consume(state, []), do: {:ok, state}

  defp consume(state, [bytes | rest]) do
    room = state.config.part_size - state.size

    if byte_size(bytes) < room do
      consume(
        %{state | buffer: [bytes | state.buffer], size: state.size + byte_size(bytes)},
        rest
      )
    else
      <<head::binary-size(^room), tail::binary>> = bytes

      with {:ok, state} <- send_part(state, head) do
        consume(state, if(tail == "", do: rest, else: [tail | rest]))
      end
    end
  end

  defp send_part(state, last) do
    bytes = IO.iodata_to_binary([Enum.reverse(state.buffer), last])
    n = state.number
    result = state.config.upload_part.(state.upload, n, bytes)

    with {:ok, receipt} <- result!(result, :upload_part) do
      {:ok, %{state | buffer: [], size: 0, number: n + 1, parts: [{n, receipt} | state.parts]}}
    end
  end

  defp complete(%{size: 0} = state) do
    result!(state.config.complete.(state.upload, Enum.reverse(state.parts)), :complete)
  end

  defp complete(state) do
    with {:ok, state} <- send_part(state, ""), do: complete(state)
  end
end
