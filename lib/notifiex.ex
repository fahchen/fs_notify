defmodule Notifiex do
  @moduledoc """
  Filesystem watcher backed by notify-rs (via Rustler).

  Watch one or more paths and receive events in your process as
  `{:notifiex_event, watcher_ref, [%Notifiex.Event{}]}`.

      {:ok, ref} = Notifiex.watch("/some/dir", recursive: true, filter: [:create, :remove], debounce: 100)
      {:ok, ref} = Notifiex.watch(["/dir/a", "/dir/b"])
      receive do
        {:notifiex_event, ^ref, events} -> handle(events)
      end
      Notifiex.unwatch(ref)
  """

  alias Notifiex.Watcher

  @doc """
  Start watching `path` (a path or a list of paths). Returns `{:ok, ref}` where
  `ref` is the watcher pid.

  Options are forwarded to `Notifiex.Watcher` (`:recursive`, `:filter`,
  `:debounce`, `:subscriber`). `:subscriber` defaults to the calling process.
  """
  @spec watch(binary() | [binary()], keyword()) :: {:ok, pid()} | {:error, term()}
  def watch(path, opts \\ []) do
    opts =
      opts
      |> Keyword.put(:path, path)
      |> Keyword.put_new(:subscriber, self())

    DynamicSupervisor.start_child(Notifiex.Supervisor, {Watcher, opts})
  end

  @doc "Stop the watcher identified by `ref`."
  @spec unwatch(pid()) :: :ok
  def unwatch(ref) do
    case DynamicSupervisor.terminate_child(Notifiex.Supervisor, ref) do
      :ok -> :ok
      {:error, :not_found} -> :ok
    end
  end
end
