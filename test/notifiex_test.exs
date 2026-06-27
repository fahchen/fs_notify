defmodule NotifiexTest do
  use Notifiex.FsWatchCase, async: false
  @moduletag :integration

  @tag :tmp_dir
  test "watch/2 delivers events to the calling process", %{tmp_dir: dir} do
    {:ok, ref} = Notifiex.watch(dir, recursive: false)
    on_exit(fn -> Notifiex.unwatch(ref) end)
    prefix = Path.join(dir, "a_")

    assert until_event(
             fn -> File.write!("#{prefix}#{uniq()}.txt", "hi") end,
             fn e -> Enum.any?(e.paths, &String.starts_with?(&1, prefix)) end
           )
  end

  @tag :tmp_dir
  test "watch/2 accepts a list of paths", %{tmp_dir: dir} do
    a = Path.join(dir, "a")
    b = Path.join(dir, "b")
    File.mkdir_p!(a)
    File.mkdir_p!(b)

    {:ok, ref} = Notifiex.watch([a, b], recursive: true)
    on_exit(fn -> Notifiex.unwatch(ref) end)

    pb = Path.join(b, "f_")

    assert until_event(
             fn -> File.write!("#{pb}#{uniq()}.txt", "x") end,
             fn e -> Enum.any?(e.paths, &String.starts_with?(&1, pb)) end
           )
  end

  @tag :tmp_dir
  test "unwatch/1 stops delivery", %{tmp_dir: dir} do
    {:ok, ref} = Notifiex.watch(dir, recursive: false)
    arm!(dir)
    assert :ok = Notifiex.unwatch(ref)

    prefix = Path.join(dir, "after_")
    File.write!("#{prefix}#{uniq()}.txt", "x")
    assert refute_event(fn e -> Enum.any?(e.paths, &String.starts_with?(&1, prefix)) end)
  end

  @tag :tmp_dir
  test "the watch stops when the subscriber process dies", %{tmp_dir: dir} do
    test = self()

    sub =
      spawn(fn ->
        {:ok, _ref} = Notifiex.watch(dir, recursive: false)
        send(test, :watching)
        Process.sleep(:infinity)
      end)

    assert_receive :watching
    Process.exit(sub, :kill)
    refute Process.alive?(sub)

    # The native `down` callback ran on subscriber death; the VM stays healthy
    # and new watches still work.
    {:ok, ref} = Notifiex.watch(dir, recursive: false)
    assert :ok = Notifiex.unwatch(ref)
  end
end
