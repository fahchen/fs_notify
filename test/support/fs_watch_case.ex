defmodule FsNotify.FsWatchCase do
  @moduledoc """
  Shared helpers for tests that drive a real filesystem watcher.

  Filesystem backends are asynchronous and (on macOS/FSEvents) silently drop
  events that occur before the stream is live, so `arm!/1` proves a directory's
  stream is delivering before the test triggers the change it asserts on. Tests
  then use plain `assert_receive`/`refute_receive`, pinning the path so the
  assertion ignores unrelated events.
  """
  use ExUnit.CaseTemplate

  using do
    quote do
      import FsNotify.FsWatchCase

      # `@fs ["a/", "b", "c/d/e"]` pre-creates, under `tmp_dir`: dir `a`, file
      # `b`, and file `c/d/e` (with dirs `c` and `c/d`). Trailing `/` = dir.
      ExUnit.Case.register_attribute(__MODULE__, :fs)
    end
  end

  import ExUnit.Assertions, only: [flunk: 1]
  import ExUnit.Callbacks, only: [on_exit: 1, setup: 2]

  setup context do
    if dir = context[:tmp_dir] do
      for entry <- context.registered[:fs] || [], do: create_entry(dir, entry)
    end

    :ok
  end

  defp create_entry(dir, entry) do
    path = Path.join(dir, entry)

    if String.ends_with?(entry, "/") do
      File.mkdir_p!(path)
    else
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, "")
    end
  end

  def uniq, do: System.unique_integer([:positive])

  @doc """
  Bring a watcher's stream live for `probe_dir` by writing a unique sentinel
  there until its event is observed (so later writes are not dropped).
  """
  def arm!(probe_dir) do
    sentinel = Path.join(probe_dir, ".fs_notify_arm_#{uniq()}")
    arm_loop(sentinel, 50)
  end

  defp arm_loop(_sentinel, 0), do: flunk("watcher never armed")

  defp arm_loop(sentinel, attempts) do
    File.write!(sentinel, "x")

    receive do
      {:fs_notify_event, %FsNotify.Event{paths: paths}} ->
        if sentinel in paths, do: File.rm(sentinel), else: arm_loop(sentinel, attempts)
    after
      200 -> arm_loop(sentinel, attempts - 1)
    end
  end

  @doc "Start a native watcher and release its OS stream when the test ends."
  def start_watcher(paths, recursive, debounce \\ 0, backend \\ :recommended, poll_interval \\ 0) do
    opts = %{
      recursive: recursive,
      debounce: debounce,
      backend: backend,
      poll_interval: poll_interval
    }

    {:ok, res} = FsNotify.Native.watch(self(), paths, opts)
    on_exit(fn -> FsNotify.Native.unwatch(res) end)
    res
  end

  @doc "`start_watcher/5` + `arm!` of the first watched path. Returns the resource."
  def start_watcher!(paths, recursive, debounce \\ 0, backend \\ :recommended, poll_interval \\ 0) do
    res = start_watcher(paths, recursive, debounce, backend, poll_interval)
    arm!(paths |> List.wrap() |> hd())
    res
  end

  @doc """
  `FsNotify.watch/2` + auto-`unwatch` on exit + `arm!`, returning the ref.

  `opts` are forwarded to `FsNotify.watch/2`. `:arm` picks the directory to arm
  (default: the first watched path) — pass a subdirectory for recursive watches.
  """
  def start_watch!(paths, opts \\ []) do
    {arm_dir, watch_opts} = Keyword.pop(opts, :arm)
    {:ok, ref} = FsNotify.watch(paths, watch_opts)
    on_exit(fn -> FsNotify.unwatch(ref) end)
    arm!(arm_dir || paths |> List.wrap() |> hd())
    ref
  end
end
