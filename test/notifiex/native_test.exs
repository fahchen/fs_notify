defmodule Notifiex.NativeTest do
  use ExUnit.Case, async: false
  @moduletag :integration

  alias Notifiex.Native

  # Wait for a {:notifiex_raw, event} matching `pred`, up to `timeout`.
  defp await_event(pred, timeout \\ 3000) do
    receive do
      {:notifiex_raw, e} -> if pred.(e), do: true, else: await_event(pred, timeout)
    after
      timeout -> false
    end
  end

  # Assert no event matching `pred` arrives within `window` ms.
  defp refute_event(pred, window \\ 1000) do
    deadline = System.monotonic_time(:millisecond) + window
    do_refute(pred, deadline)
  end

  defp do_refute(pred, deadline) do
    remaining = deadline - System.monotonic_time(:millisecond)

    if remaining <= 0 do
      true
    else
      receive do
        {:notifiex_raw, e} -> if pred.(e), do: false, else: do_refute(pred, deadline)
      after
        remaining -> true
      end
    end
  end

  # FSEvents (macOS) arms its stream asynchronously and silently drops events
  # that occur before it is live, and a recursive subtree can take extra time
  # to register under load. Rather than guess a delay, keep performing `write`
  # until an event matching `pred` arrives. A unique path lets the caller match
  # precisely and ignore stale mailbox messages from prior watchers.
  defp until_event(write, pred, attempts \\ 30) do
    Enum.reduce_while(1..attempts, false, fn _, _ ->
      write.()
      # Window must exceed FSEvents' batching latency (~1s) so a post-arm write
      # is not missed; inotify delivers far sooner so this only adds slack.
      if await_event(pred, 500), do: {:halt, true}, else: {:cont, false}
    end)
  end

  # Bring a watcher's stream live for `probe_dir` by writing a unique sentinel
  # there until its event is observed.
  defp arm!(probe_dir) do
    sentinel = Path.join(probe_dir, ".notifiex_arm_#{System.unique_integer([:positive])}")
    armed? = until_event(fn -> File.write!(sentinel, "x") end, &(sentinel in &1.paths))
    if armed?, do: File.rm(sentinel), else: flunk("watcher never armed")
  end

  @tag :tmp_dir
  test "T14: creating a file in the watched dir delivers an event for it", %{tmp_dir: dir} do
    assert {:ok, _res} = Native.watcher_create(self(), dir, false)
    arm!(dir)
    prefix = Path.join(dir, "a_")

    # notify's event *kinds* vary by platform (Create on macOS/FSEvents, but a
    # write may surface as Modify/Access on Linux/inotify), so assert on the
    # path, not the kind. Each retry creates a brand-new file.
    assert until_event(
             fn -> File.write!(prefix <> "#{System.unique_integer([:positive])}.txt", "hi") end,
             fn e -> Enum.any?(e.paths, &String.starts_with?(&1, prefix)) end
           )
  end

  @tag :tmp_dir
  test "T15: recursive:true delivers nested create; recursive:false does not", %{tmp_dir: dir} do
    sub = Path.join(dir, "sub")
    File.mkdir_p!(sub)
    nested = Path.join(sub, "b.txt")

    # non-recursive: arm on the root, then a nested change must NOT arrive
    {:ok, res_nr} = Native.watcher_create(self(), dir, false)
    arm!(dir)
    File.write!(nested, "x")
    assert refute_event(fn e -> nested in e.paths end)
    Native.watcher_unwatch(res_nr)

    # recursive: a nested change must arrive
    nested2 = Path.join(sub, "c.txt")
    {:ok, _res_r} = Native.watcher_create(self(), dir, true)
    assert until_event(fn -> File.write!(nested2, "y") end, &(nested2 in &1.paths))
  end

  test "T16: watcher_create on non-existent path returns {:error, _}" do
    assert {:error, _reason} = Native.watcher_create(self(), "/no/such/notifiex/path", false)
  end
end
