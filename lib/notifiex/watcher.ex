defmodule Notifiex.Watcher do
  @moduledoc """
  A GenServer that owns a native filesystem watcher and forwards events to a
  subscriber process.

  Events are delivered as `{:notifiex_event, watcher_pid, [%Notifiex.Event{}]}`
  (always a list). Supports kind filtering and debounce coalescing.

  Options:
    * `:path` (required) — a path or list of paths (directory or file) to watch
    * `:recursive` (default `true`)
    * `:subscriber` (default: the calling process)
    * `:filter` (default `:all`) — `:all` or a list of kinds to keep
    * `:debounce` (default `0`) — ms window to coalesce bursts; `0` disables
    * `:name` — optional GenServer name
  """
  use GenServer

  alias Notifiex.{Event, Native}

  @doc """
  Start a watcher.

  See the module documentation for supported options. `:subscriber` defaults to
  the calling process. Returns `{:error, reason}` if the native watcher cannot
  be created (e.g. the path does not exist).
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {gen_opts, opts} = Keyword.split(opts, [:name])
    subscriber = Keyword.get(opts, :subscriber, self())
    GenServer.start_link(__MODULE__, {opts, subscriber}, gen_opts)
  end

  @doc "Stop the watcher, releasing the native watcher and its OS handle."
  @spec stop(GenServer.server()) :: :ok
  def stop(server), do: GenServer.stop(server)

  @impl true
  def init({opts, subscriber}) do
    paths = opts |> Keyword.fetch!(:path) |> List.wrap()
    recursive = Keyword.get(opts, :recursive, true)

    case Native.watcher_create(self(), paths, recursive) do
      {:ok, resource} ->
        {:ok,
         %{
           resource: resource,
           subscriber: subscriber,
           filter: Keyword.get(opts, :filter, :all),
           debounce: Keyword.get(opts, :debounce, 0),
           buffer: [],
           timer: nil
         }}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl true
  def handle_info({:notifiex_raw, raw}, state) do
    event = Event.from_raw(raw)

    if Event.matches?(event, state.filter) do
      {:noreply, accept(event, state)}
    else
      {:noreply, state}
    end
  end

  def handle_info(:flush, %{buffer: []} = state) do
    {:noreply, %{state | timer: nil}}
  end

  def handle_info(:flush, state) do
    emit(state.subscriber, Enum.reverse(state.buffer))
    {:noreply, %{state | buffer: [], timer: nil}}
  end

  defp accept(event, %{debounce: 0} = state) do
    emit(state.subscriber, [event])
    state
  end

  defp accept(event, state) do
    timer = state.timer || Process.send_after(self(), :flush, state.debounce)
    %{state | buffer: [event | state.buffer], timer: timer}
  end

  defp emit(subscriber, events) do
    send(subscriber, {:notifiex_event, self(), events})
  end
end
