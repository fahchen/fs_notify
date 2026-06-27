defmodule Notifiex.FsWatchCase do
  @moduledoc """
  Shared helpers for tests that drive a real filesystem watcher.

  Filesystem backends are asynchronous and (on macOS/FSEvents) silently drop
  events that predate the armed stream, so these helpers keep triggering a
  write while continuously draining events, rather than guessing a delay.
  """
  use ExUnit.CaseTemplate

  using do
    quote do
      import Notifiex.FsWatchCase
    end
  end

  import ExUnit.Assertions, only: [flunk: 1]
  import ExUnit.Callbacks, only: [on_exit: 1]

  def now, do: System.monotonic_time(:millisecond)

  def uniq, do: System.unique_integer([:positive])

  @doc "Drain `{:notifiex_event, %Event{}}` until one matches `pred` or `deadline` passes."
  def await_event(pred, deadline) do
    remaining = deadline - now()

    if remaining <= 0 do
      false
    else
      receive do
        {:notifiex_event, %Notifiex.Event{} = e} -> pred.(e) or await_event(pred, deadline)
      after
        remaining -> false
      end
    end
  end

  @doc "Trigger `write` repeatedly while draining, until an event matches `pred` or `timeout`."
  def until_event(write, pred, timeout \\ 10_000) do
    writer = Task.async(fn -> write_loop(write) end)

    try do
      await_event(pred, now() + timeout)
    after
      Task.shutdown(writer, :brutal_kill)
    end
  end

  defp write_loop(write) do
    write.()
    Process.sleep(100)
    write_loop(write)
  end

  @doc "Assert no event matching `pred` arrives within `window` ms."
  def refute_event(pred, window \\ 1500) do
    not await_event(pred, now() + window)
  end

  @doc "Bring a watcher's stream live for `probe_dir` by writing a unique sentinel until seen."
  def arm!(probe_dir) do
    sentinel = Path.join(probe_dir, ".notifiex_arm_#{uniq()}")

    if until_event(fn -> File.write!(sentinel, "x") end, &(sentinel in &1.paths)) do
      File.rm(sentinel)
    else
      flunk("watcher never armed")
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
