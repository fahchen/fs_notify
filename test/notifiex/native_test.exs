defmodule Notifiex.NativeTest do
  use ExUnit.Case, async: false
  @moduletag :integration

  alias Notifiex.Native

  defp now, do: System.monotonic_time(:millisecond)

  # Drain {:notifiex_raw, _} messages until one matches `pred` or `deadline`
  # passes. Draining continuously (rather than polling a fixed window) avoids
  # resonating with the backend's delivery latency.
  defp await_event(pred, deadline) do
    remaining = deadline - now()

    if remaining <= 0 do
      false
    else
      receive do
        {:notifiex_raw, e} -> pred.(e) or await_event(pred, deadline)
      after
        remaining -> false
      end
    end
  end

  # Trigger `write` repeatedly from a helper process while the caller drains
  # events, until one matches `pred` or `timeout` elapses. The continuous
  # writer defeats FSEvents' habit of dropping events that predate the armed
  # stream, without guessing a delay; inotify just matches on the first write.
  defp until_event(write, pred, timeout \\ 10_000) do
    writer = spawn(fn -> write_loop(write) end)

    try do
      await_event(pred, now() + timeout)
    after
      Process.exit(writer, :kill)
    end
  end

  defp write_loop(write) do
    write.()
    Process.sleep(100)
    write_loop(write)
  end

  # Assert no event matching `pred` arrives within `window` ms.
  defp refute_event(pred, window \\ 1500) do
    deadline = now() + window
    not await_event(pred, deadline)
  end

  # Bring a watcher's stream live for `probe_dir` by writing a unique sentinel
  # there until its event is observed. A unique path ignores stale mailbox
  # messages from a previously-stopped watcher on the same directory.
  defp arm!(probe_dir) do
    sentinel = Path.join(probe_dir, ".notifiex_arm_#{System.unique_integer([:positive])}")

    if until_event(fn -> File.write!(sentinel, "x") end, &(sentinel in &1.paths)) do
      File.rm(sentinel)
    else
      flunk("watcher never armed")
    end
  end

  defp uniq, do: System.unique_integer([:positive])

  # Start a watcher and release its OS stream when the test ends, so streams
  # don't accumulate across the suite and saturate the backend.
  defp start_watcher(paths, recursive) do
    {:ok, res} = Native.watcher_create(self(), paths, recursive)
    on_exit(fn -> Native.watcher_unwatch(res) end)
    res
  end

  @tag :tmp_dir
  test "T14: creating a file in the watched dir delivers an event for it", %{tmp_dir: dir} do
    start_watcher([dir], false)
    prefix = Path.join(dir, "a_")

    # notify's event *kinds* vary by platform (Create on macOS/FSEvents, but a
    # write may surface as Modify/Access on Linux/inotify), so assert on the
    # path, not the kind. Each write uses a fresh name.
    assert until_event(
             fn -> File.write!("#{prefix}#{uniq()}.txt", "hi") end,
             fn e -> Enum.any?(e.paths, &String.starts_with?(&1, prefix)) end
           )
  end

  @tag :tmp_dir
  test "T15: recursive:true delivers nested change; recursive:false does not", %{tmp_dir: dir} do
    # Independent roots so neither watcher reuses a path the other tore down.
    nr_root = Path.join(dir, "nr")
    nr_sub = Path.join(nr_root, "sub")
    File.mkdir_p!(nr_sub)
    nested = Path.join(nr_sub, "b.txt")

    # non-recursive: arm on the root, then a nested change must NOT arrive
    start_watcher([nr_root], false)
    arm!(nr_root)
    File.write!(nested, "x")
    assert refute_event(fn e -> nested in e.paths end)

    # recursive (separate root): a nested change must arrive
    rec_root = Path.join(dir, "rec")
    rec_sub = Path.join(rec_root, "sub")
    File.mkdir_p!(rec_sub)
    start_watcher([rec_root], true)
    nprefix = Path.join(rec_sub, "c_")

    assert until_event(
             fn -> File.write!("#{nprefix}#{uniq()}.txt", "y") end,
             fn e -> Enum.any?(e.paths, &String.starts_with?(&1, nprefix)) end
           )
  end

  test "T16: watcher_create on non-existent path returns {:error, _}" do
    assert {:error, _reason} = Native.watcher_create(self(), ["/no/such/notifiex/path"], false)
  end

  @tag :tmp_dir
  test "T17: a single watcher delivers events for multiple watched paths", %{tmp_dir: dir} do
    a = Path.join(dir, "a")
    b = Path.join(dir, "b")
    File.mkdir_p!(a)
    File.mkdir_p!(b)

    start_watcher([a, b], true)

    pa = Path.join(a, "fa_")
    pb = Path.join(b, "fb_")

    assert until_event(
             fn -> File.write!("#{pa}#{uniq()}.txt", "x") end,
             fn e -> Enum.any?(e.paths, &String.starts_with?(&1, pa)) end
           )

    assert until_event(
             fn -> File.write!("#{pb}#{uniq()}.txt", "y") end,
             fn e -> Enum.any?(e.paths, &String.starts_with?(&1, pb)) end
           )
  end
end
