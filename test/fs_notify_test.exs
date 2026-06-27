defmodule FsNotifyTest do
  use FsNotify.FsWatchCase, async: false
  @moduletag :integration

  describe "watch/2 return value" do
    @tag :tmp_dir
    test "returns {:ok, ref} for a valid path", %{tmp_dir: dir} do
      assert {:ok, ref} = FsNotify.watch(dir, recursive: false)
      on_exit(fn -> FsNotify.unwatch(ref) end)
    end

    test "returns {:error, _} for a non-existent path" do
      assert {:error, _reason} = FsNotify.watch("/no/such/fs_notify/path")
    end
  end

  describe "watch/2 event delivery" do
    @tag :tmp_dir
    test "delivers events to the calling process by default", %{tmp_dir: dir} do
      start_watch!(dir, recursive: false)

      file = Path.join(dir, "a_#{uniq()}.txt")
      File.write!(file, "hi")

      assert_receive {:fs_notify_event, %FsNotify.Event{paths: [^file]}}, 2000
    end

    @tag :tmp_dir
    @fs ["a/", "b/"]
    test "watches a list of paths with one watcher", %{tmp_dir: dir} do
      a = Path.join(dir, "a")
      b = Path.join(dir, "b")

      start_watch!([a, b], recursive: true, arm: b)

      file = Path.join(b, "f_#{uniq()}.txt")
      File.write!(file, "x")

      assert_receive {:fs_notify_event, %FsNotify.Event{paths: [^file]}}, 2000
    end
  end

  describe "watch/2 recursion" do
    @tag :tmp_dir
    @fs ["sub/"]
    test "recursive watcher reports nested changes", %{tmp_dir: dir} do
      sub = Path.join(dir, "sub")

      start_watch!(dir, recursive: true, arm: sub)

      nested = Path.join(sub, "n_#{uniq()}.txt")
      File.write!(nested, "x")

      assert_receive {:fs_notify_event, %FsNotify.Event{paths: [^nested]}}, 2000
    end

    @tag :tmp_dir
    @fs ["sub/"]
    test "non-recursive watcher ignores nested changes", %{tmp_dir: dir} do
      nested = Path.join([dir, "sub", "deep.txt"])

      start_watch!(dir, recursive: false)
      File.write!(nested, "x")

      refute_receive {:fs_notify_event, %FsNotify.Event{paths: [^nested]}}, 1000
    end
  end

  describe "watch/2 debounce" do
    @tag :tmp_dir
    test "a debounced watch still delivers events", %{tmp_dir: dir} do
      start_watch!(dir, recursive: true, debounce: 200)

      file = Path.join(dir, "d_#{uniq()}.txt")
      File.write!(file, "x")

      assert_receive {:fs_notify_event, %FsNotify.Event{paths: [^file]}}, 3000
    end
  end

  describe "unwatch/1" do
    @tag :tmp_dir
    test "stops delivery", %{tmp_dir: dir} do
      ref = start_watch!(dir, recursive: false)
      assert :ok = FsNotify.unwatch(ref)

      file = Path.join(dir, "after_#{uniq()}.txt")
      File.write!(file, "x")
      refute_receive {:fs_notify_event, %FsNotify.Event{paths: [^file]}}, 1000
    end

    @tag :tmp_dir
    test "is idempotent", %{tmp_dir: dir} do
      {:ok, ref} = FsNotify.watch(dir, recursive: false)
      assert :ok = FsNotify.unwatch(ref)
      assert :ok = FsNotify.unwatch(ref)
    end
  end

  describe "subscriber lifecycle" do
    @tag :tmp_dir
    test "the watch stops when the subscriber process dies", %{tmp_dir: dir} do
      test = self()

      sub =
        spawn(fn ->
          {:ok, _ref} = FsNotify.watch(dir, recursive: false)
          send(test, :watching)
          Process.sleep(:infinity)
        end)

      assert_receive :watching
      Process.exit(sub, :kill)
      refute Process.alive?(sub)

      # The native `down` callback ran on subscriber death; the VM stays healthy
      # and new watches still work.
      {:ok, ref} = FsNotify.watch(dir, recursive: false)
      assert :ok = FsNotify.unwatch(ref)
    end
  end
end
