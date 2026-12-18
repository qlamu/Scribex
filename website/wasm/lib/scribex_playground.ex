defmodule ScribexPlayground do
  @moduledoc false
  use Application
  use GenServer

  @impl Application
  def start(_type, _args), do: GenServer.start_link(__MODULE__, nil, name: :scribex)

  @impl GenServer
  def init(nil), do: {:ok, nil}

  @impl GenServer
  def handle_call([source, debug], _from, nil) do
    reply =
      case Playground.render(source, debug) do
        {:ok, pdf} -> ["ok", pdf |> IO.iodata_to_binary() |> Base.encode64()]
        {:error, message} -> ["error", message]
      end

    {:reply, reply, nil}
  end
end
