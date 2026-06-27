defmodule FsNotify.NativeTest do
  use FsNotify.FsWatchCase, async: false
  @moduletag :integration

  alias FsNotify.Native

  @tag :tmp_dir
  test "creating a file in the watched dir delivers an event for it", %{tmp_dir: dir} do
    start_watcher!([dir], false)

    file = Path.join(dir, "a_#{uniq()}.txt")
    File.write!(file, "hi")

    assert_receive {:fs_notify_event, %FsNotify.Event{paths: [^file]}}, 2000
  end

  @tag :tmp_dir
  @fs ["sub/"]
  test "non-recursive watcher ignores nested changes", %{tmp_dir: dir} do
    nested = Path.join([dir, "sub", "b.txt"])

    start_watcher!([dir], false)
    File.write!(nested, "x")

    refute_receive {:fs_notify_event, %FsNotify.Event{paths: [^nested]}}, 1000
  end

  @tag :tmp_dir
  @fs ["sub/"]
  test "recursive watcher reports nested changes", %{tmp_dir: dir} do
    sub = Path.join(dir, "sub")

    start_watcher([dir], true)
    arm!(sub)

    nested = Path.join(sub, "c_#{uniq()}.txt")
    File.write!(nested, "y")

    assert_receive {:fs_notify_event, %FsNotify.Event{paths: [^nested]}}, 2000
  end

  @tag :tmp_dir
  @fs ["a/", "b", "c/d/e"]
  test "@fs pre-creates dirs (trailing /) and files (with parents)", %{tmp_dir: dir} do
    assert File.dir?(Path.join(dir, "a"))
    assert File.regular?(Path.join(dir, "b"))
    assert File.dir?(Path.join(dir, "c/d"))
    assert File.regular?(Path.join([dir, "c", "d", "e"]))
  end

  @tag :tmp_dir
  test "event detail is a bare atom or a {atom, atom} tuple", %{tmp_dir: dir} do
    start_watcher!([dir], true)

    file = Path.join(dir, "det_#{uniq()}.txt")
    File.write!(file, "x")

    assert_receive {:fs_notify_event, %FsNotify.Event{paths: [^file], detail: detail}}, 2000

    assert is_atom(detail) or
             (is_tuple(detail) and tuple_size(detail) == 2 and
                detail |> Tuple.to_list() |> Enum.all?(&is_atom/1))
  end

  @tag :tmp_dir
  test "create, modify, and remove each deliver their kind", %{tmp_dir: dir} do
    start_watcher!([dir], true)
    file = Path.join(dir, "life_#{uniq()}.txt")

    # Wait for each event before the next op so the backend doesn't coalesce them.
    File.write!(file, "a")
    assert_receive {:fs_notify_event, %FsNotify.Event{kind: :create, paths: [^file]}}, 2000

    File.write!(file, "b")
    assert_receive {:fs_notify_event, %FsNotify.Event{kind: :modify, paths: [^file]}}, 2000

    File.rm!(file)
    assert_receive {:fs_notify_event, %FsNotify.Event{kind: :remove, paths: [^file]}}, 2000
  end

  test "watch on non-existent path returns {:error, _}" do
    opts = %{recursive: false, debounce: 0, backend: :recommended, poll_interval: 0}
    assert {:error, _reason} = Native.watch(self(), ["/no/such/fs_notify/path"], opts)
  end

  @tag :tmp_dir
  test "the poll backend delivers events", %{tmp_dir: dir} do
    start_watcher!([dir], true, 0, :poll, 100)

    file = Path.join(dir, "p_#{uniq()}.txt")
    File.write!(file, "x")

    assert_receive {:fs_notify_event, %FsNotify.Event{paths: [^file]}}, 3000
  end

  @tag :tmp_dir
  @fs ["a/", "b/"]
  test "a single watcher delivers events for multiple watched paths", %{tmp_dir: dir} do
    a = Path.join(dir, "a")
    b = Path.join(dir, "b")

    start_watcher([a, b], true)

    arm!(a)
    file_a = Path.join(a, "fa_#{uniq()}.txt")
    File.write!(file_a, "x")
    assert_receive {:fs_notify_event, %FsNotify.Event{paths: [^file_a]}}, 2000

    arm!(b)
    file_b = Path.join(b, "fb_#{uniq()}.txt")
    File.write!(file_b, "y")
    assert_receive {:fs_notify_event, %FsNotify.Event{paths: [^file_b]}}, 2000
  end

  @tag :tmp_dir
  test "a debounced watcher still delivers events", %{tmp_dir: dir} do
    start_watcher!([dir], true, 200)

    file = Path.join(dir, "d_#{uniq()}.txt")
    File.write!(file, "x")

    assert_receive {:fs_notify_event, %FsNotify.Event{paths: [^file]}}, 3000
  end
end
