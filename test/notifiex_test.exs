defmodule NotifiexTest do
  use Notifiex.FsWatchCase, async: false
  @moduletag :integration

  describe "watch/2 return value" do
    @tag :tmp_dir
    test "returns {:ok, ref} for a valid path", %{tmp_dir: dir} do
      assert {:ok, ref} = Notifiex.watch(dir, recursive: false)
      on_exit(fn -> Notifiex.unwatch(ref) end)
    end

    test "returns {:error, _} for a non-existent path" do
      assert {:error, _reason} = Notifiex.watch("/no/such/notifiex/path")
    end
  end

  describe "watch/2 event delivery" do
    @tag :tmp_dir
    test "delivers events to the calling process by default", %{tmp_dir: dir} do
      {:ok, ref} = Notifiex.watch(dir, recursive: false)
      on_exit(fn -> Notifiex.unwatch(ref) end)
      arm!(dir)

      file = Path.join(dir, "a_#{uniq()}.txt")
      File.write!(file, "hi")

      assert_receive {:notifiex_event, %Notifiex.Event{paths: [^file]}}, 2000
    end

    @tag :tmp_dir
    test "delivers events to a custom :subscriber", %{tmp_dir: dir} do
      relay = relay_events(self())
      {:ok, ref} = Notifiex.watch(dir, subscriber: relay, recursive: false)
      on_exit(fn -> Notifiex.unwatch(ref) end)
      # events go to `relay`, which forwards them back to this process
      arm!(dir)

      file = Path.join(dir, "sub_#{uniq()}.txt")
      File.write!(file, "hi")

      assert_receive {:notifiex_event, %Notifiex.Event{paths: [^file]}}, 2000
    end

    @tag :tmp_dir
    test "watches a list of paths with one watcher", %{tmp_dir: dir} do
      a = Path.join(dir, "a")
      b = Path.join(dir, "b")
      File.mkdir_p!(a)
      File.mkdir_p!(b)

      {:ok, ref} = Notifiex.watch([a, b], recursive: true)
      on_exit(fn -> Notifiex.unwatch(ref) end)
      arm!(b)

      file = Path.join(b, "f_#{uniq()}.txt")
      File.write!(file, "x")

      assert_receive {:notifiex_event, %Notifiex.Event{paths: [^file]}}, 2000
    end
  end

  describe "watch/2 recursion" do
    @tag :tmp_dir
    test "recursive watcher reports nested changes", %{tmp_dir: dir} do
      sub = Path.join(dir, "sub")
      File.mkdir_p!(sub)

      {:ok, ref} = Notifiex.watch(dir, recursive: true)
      on_exit(fn -> Notifiex.unwatch(ref) end)
      arm!(sub)

      nested = Path.join(sub, "n_#{uniq()}.txt")
      File.write!(nested, "x")

      assert_receive {:notifiex_event, %Notifiex.Event{paths: [^nested]}}, 2000
    end

    @tag :tmp_dir
    test "non-recursive watcher ignores nested changes", %{tmp_dir: dir} do
      sub = Path.join(dir, "sub")
      File.mkdir_p!(sub)
      nested = Path.join(sub, "deep.txt")

      {:ok, ref} = Notifiex.watch(dir, recursive: false)
      on_exit(fn -> Notifiex.unwatch(ref) end)
      arm!(dir)
      File.write!(nested, "x")

      refute_receive {:notifiex_event, %Notifiex.Event{paths: [^nested]}}, 1000
    end
  end

  describe "watch/2 debounce" do
    @tag :tmp_dir
    test "a debounced watch still delivers events", %{tmp_dir: dir} do
      {:ok, ref} = Notifiex.watch(dir, recursive: true, debounce: 200)
      on_exit(fn -> Notifiex.unwatch(ref) end)
      arm!(dir)

      file = Path.join(dir, "d_#{uniq()}.txt")
      File.write!(file, "x")

      assert_receive {:notifiex_event, %Notifiex.Event{paths: [^file]}}, 3000
    end
  end

  describe "unwatch/1" do
    @tag :tmp_dir
    test "stops delivery", %{tmp_dir: dir} do
      {:ok, ref} = Notifiex.watch(dir, recursive: false)
      arm!(dir)
      assert :ok = Notifiex.unwatch(ref)

      file = Path.join(dir, "after_#{uniq()}.txt")
      File.write!(file, "x")
      refute_receive {:notifiex_event, %Notifiex.Event{paths: [^file]}}, 1000
    end

    @tag :tmp_dir
    test "is idempotent", %{tmp_dir: dir} do
      {:ok, ref} = Notifiex.watch(dir, recursive: false)
      assert :ok = Notifiex.unwatch(ref)
      assert :ok = Notifiex.unwatch(ref)
    end
  end

  describe "subscriber lifecycle" do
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
end
