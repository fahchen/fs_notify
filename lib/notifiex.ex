defmodule Notifiex do
  @moduledoc """
  Filesystem watcher backed by notify-rs (via Rustler).

  Watch one or more paths and receive each filesystem event in your process as
  `{:notifiex_event, %Notifiex.Event{}}` — one message per event.

      {:ok, ref} = Notifiex.watch("/some/dir", recursive: true)
      {:ok, ref} = Notifiex.watch(["/dir/a", "/dir/b"])
      receive do
        {:notifiex_event, %Notifiex.Event{kind: kind, paths: paths}} -> handle(kind, paths)
      end
      Notifiex.unwatch(ref)

  The watch is tied to the subscriber process: it stops automatically when that
  process dies (and also if `ref` is garbage-collected). `unwatch/1` stops it
  eagerly.
  """

  @doc """
  Start watching `path` (a path or a list of paths).

  Returns `{:ok, ref}`; keep `ref` for as long as you want to watch. Options:

    * `:recursive` (default `true`) — watch subdirectories
    * `:subscriber` (default: the calling process) — process that receives events
    * `:debounce` (default `0`) — coalesce events over this many ms (notify-rs
      debouncer); `0` disables debouncing
    * `:backend` (default `:recommended`) — `:recommended` (the OS-native
      backend) or `:poll` (portable polling watcher)
    * `:poll_interval` (default `0`) — poll interval in ms for the `:poll`
      backend; `0` uses notify's default

  ## Examples

      {:ok, ref} = Notifiex.watch("/tmp/dir", recursive: true)
      {:ok, ref} = Notifiex.watch(["/tmp/a", "/tmp/b"], debounce: 100)
      {:ok, ref} = Notifiex.watch("/tmp/dir", backend: :poll, poll_interval: 200)
  """
  @spec watch(binary() | [binary()], keyword()) :: {:ok, reference()} | {:error, binary()}
  def watch(path, opts \\ []) do
    subscriber = Keyword.get(opts, :subscriber, self())
    recursive = Keyword.get(opts, :recursive, true)
    debounce = Keyword.get(opts, :debounce, 0)
    backend = opts |> Keyword.get(:backend, :recommended) |> to_string()
    poll_interval = Keyword.get(opts, :poll_interval, 0)

    Notifiex.Native.watch(
      subscriber,
      List.wrap(path),
      recursive,
      debounce,
      backend,
      poll_interval
    )
  end

  @doc """
  Stop the watcher identified by `ref`.

  ## Examples

      {:ok, ref} = Notifiex.watch("/tmp/dir")
      :ok = Notifiex.unwatch(ref)
  """
  @spec unwatch(reference()) :: :ok
  def unwatch(ref), do: Notifiex.Native.unwatch(ref)
end
