defmodule Notifiex.FsWatchCase do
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
      import Notifiex.FsWatchCase
    end
  end

  import ExUnit.Assertions, only: [flunk: 1]
  import ExUnit.Callbacks, only: [on_exit: 1]

  def uniq, do: System.unique_integer([:positive])

  @doc """
  Bring a watcher's stream live for `probe_dir` by writing a unique sentinel
  there until its event is observed (so later writes are not dropped).
  """
  def arm!(probe_dir) do
    sentinel = Path.join(probe_dir, ".notifiex_arm_#{uniq()}")
    arm_loop(sentinel, 50)
  end

  defp arm_loop(_sentinel, 0), do: flunk("watcher never armed")

  defp arm_loop(sentinel, attempts) do
    File.write!(sentinel, "x")

    receive do
      {:notifiex_event, %Notifiex.Event{paths: paths}} ->
        if sentinel in paths, do: File.rm(sentinel), else: arm_loop(sentinel, attempts)
    after
      200 -> arm_loop(sentinel, attempts - 1)
    end
  end

  @doc "Start a native watcher and release its OS stream when the test ends."
  def start_watcher(paths, recursive, debounce \\ 0) do
    {:ok, res} = Notifiex.Native.watch(self(), paths, recursive, debounce)
    on_exit(fn -> Notifiex.Native.unwatch(res) end)
    res
  end

  @doc "Start a process that forwards every `{:notifiex_event, _}` it gets to `target`."
  def relay_events(target) do
    %Task{pid: pid} = Task.async(fn -> relay_loop(target) end)
    pid
  end

  defp relay_loop(target) do
    receive do
      {:notifiex_event, _} = msg -> send(target, msg)
    end

    relay_loop(target)
  end
end
