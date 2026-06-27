defmodule Notifiex.NativeTest do
  use Notifiex.FsWatchCase, async: false
  @moduletag :integration

  alias Notifiex.Native

  @tag :tmp_dir
  test "creating a file in the watched dir delivers an event for it", %{tmp_dir: dir} do
    start_watcher([dir], false)
    arm!(dir)

    file = Path.join(dir, "a_#{uniq()}.txt")
    File.write!(file, "hi")

    assert_receive {:notifiex_event, %Notifiex.Event{paths: [^file]}}, 2000
  end

  @tag :tmp_dir
  test "non-recursive watcher ignores nested changes", %{tmp_dir: dir} do
    sub = Path.join(dir, "sub")
    File.mkdir_p!(sub)
    nested = Path.join(sub, "b.txt")

    start_watcher([dir], false)
    arm!(dir)
    File.write!(nested, "x")

    refute_receive {:notifiex_event, %Notifiex.Event{paths: [^nested]}}, 1000
  end

  @tag :tmp_dir
  test "recursive watcher reports nested changes", %{tmp_dir: dir} do
    sub = Path.join(dir, "sub")
    File.mkdir_p!(sub)

    start_watcher([dir], true)
    arm!(sub)

    nested = Path.join(sub, "c_#{uniq()}.txt")
    File.write!(nested, "y")

    assert_receive {:notifiex_event, %Notifiex.Event{paths: [^nested]}}, 2000
  end

  test "watch on non-existent path returns {:error, _}" do
    assert {:error, _reason} = Native.watch(self(), ["/no/such/notifiex/path"], false, 0)
  end

  @tag :tmp_dir
  test "a single watcher delivers events for multiple watched paths", %{tmp_dir: dir} do
    a = Path.join(dir, "a")
    b = Path.join(dir, "b")
    File.mkdir_p!(a)
    File.mkdir_p!(b)

    start_watcher([a, b], true)

    arm!(a)
    file_a = Path.join(a, "fa_#{uniq()}.txt")
    File.write!(file_a, "x")
    assert_receive {:notifiex_event, %Notifiex.Event{paths: [^file_a]}}, 2000

    arm!(b)
    file_b = Path.join(b, "fb_#{uniq()}.txt")
    File.write!(file_b, "y")
    assert_receive {:notifiex_event, %Notifiex.Event{paths: [^file_b]}}, 2000
  end

  @tag :tmp_dir
  test "a debounced watcher still delivers events", %{tmp_dir: dir} do
    start_watcher([dir], true, 200)
    arm!(dir)

    file = Path.join(dir, "d_#{uniq()}.txt")
    File.write!(file, "x")

    assert_receive {:notifiex_event, %Notifiex.Event{paths: [^file]}}, 3000
  end
end
