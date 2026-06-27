defmodule Notifiex.WatcherTest do
  use ExUnit.Case, async: false

  alias Notifiex.Watcher

  defp raw(kind, path), do: %{kind: kind, detail: :any, paths: [path]}

  describe "event forwarding" do
    @tag :tmp_dir
    test "T5: single injected raw event forwarded to subscriber as a list", %{tmp_dir: dir} do
      {:ok, w} = Watcher.start_link(path: dir, recursive: false)
      send(w, {:notifiex_raw, raw(:create, "/x/a.txt")})

      assert_receive {:notifiex_event, ^w, [%Notifiex.Event{kind: :create, paths: ["/x/a.txt"]}]}
    end

    @tag :tmp_dir
    test "T6: event whose kind is excluded by filter is dropped", %{tmp_dir: dir} do
      {:ok, w} = Watcher.start_link(path: dir, filter: [:create, :remove], recursive: false)
      send(w, {:notifiex_raw, raw(:modify, "/x/a.txt")})

      refute_receive {:notifiex_event, _, _}, 100
    end
  end

  describe "debounce" do
    @tag :tmp_dir
    test "T7: burst within debounce window coalesced into one batched msg", %{tmp_dir: dir} do
      {:ok, w} = Watcher.start_link(path: dir, debounce: 50, recursive: false)
      send(w, {:notifiex_raw, raw(:create, "/x/a")})
      send(w, {:notifiex_raw, raw(:modify, "/x/a")})
      send(w, {:notifiex_raw, raw(:remove, "/x/a")})

      assert_receive {:notifiex_event, ^w, events}, 500
      assert length(events) == 3
      assert Enum.map(events, & &1.kind) == [:create, :modify, :remove]
      refute_receive {:notifiex_event, _, _}, 100
    end

    @tag :tmp_dir
    test "T8: debounce=0 forwards each event immediately as its own msg", %{tmp_dir: dir} do
      {:ok, w} = Watcher.start_link(path: dir, debounce: 0, recursive: false)
      send(w, {:notifiex_raw, raw(:create, "/x/a")})
      send(w, {:notifiex_raw, raw(:remove, "/x/b")})

      assert_receive {:notifiex_event, ^w, [%Notifiex.Event{kind: :create}]}
      assert_receive {:notifiex_event, ^w, [%Notifiex.Event{kind: :remove}]}
    end
  end

  describe "lifecycle" do
    @tag :tmp_dir
    test "T9: after stop, subscriber receives no further msgs", %{tmp_dir: dir} do
      {:ok, w} = Watcher.start_link(path: dir)
      ref = Process.monitor(w)
      :ok = Watcher.stop(w)
      assert_receive {:DOWN, ^ref, :process, ^w, _}

      refute_receive {:notifiex_event, _, _}, 100
    end

    test "T10: start with bad path returns {:error, reason}" do
      Process.flag(:trap_exit, true)

      assert {:error, _reason} =
               Watcher.start_link(path: "/no/such/notifiex/path", subscriber: self())
    end
  end
end
