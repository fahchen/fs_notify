defmodule NotifiexTest do
  use ExUnit.Case, async: false

  defp alive_children do
    Notifiex.Supervisor
    |> DynamicSupervisor.which_children()
    |> Enum.map(fn {_, pid, _, _} -> pid end)
    |> Enum.filter(&(is_pid(&1) and Process.alive?(&1)))
  end

  @tag :tmp_dir
  test "T11: watch/2 starts a supervised watcher and returns {:ok, ref}", %{tmp_dir: dir} do
    assert {:ok, ref} = Notifiex.watch(dir, recursive: false)
    assert is_pid(ref)
    assert ref in alive_children()
    on_exit(fn -> Notifiex.unwatch(ref) end)
  end

  @tag :tmp_dir
  test "T12: unwatch/1 stops the watcher", %{tmp_dir: dir} do
    {:ok, ref} = Notifiex.watch(dir, recursive: false)
    mon = Process.monitor(ref)

    assert :ok = Notifiex.unwatch(ref)
    assert_receive {:DOWN, ^mon, :process, ^ref, _}
    refute ref in alive_children()
  end

  @tag :tmp_dir
  test "T13: watcher under supervisor restarts after a crash", %{tmp_dir: dir} do
    {:ok, ref} = Notifiex.watch(dir, recursive: false)
    mon = Process.monitor(ref)
    Process.exit(ref, :kill)
    assert_receive {:DOWN, ^mon, :process, ^ref, :killed}

    # supervisor restarts a fresh watcher (new pid)
    new_pid =
      Enum.reduce_while(1..50, nil, fn _, _ ->
        case Enum.find(alive_children(), &(&1 != ref)) do
          nil -> Process.sleep(10) && {:cont, nil}
          pid -> {:halt, pid}
        end
      end)

    assert is_pid(new_pid)
    on_exit(fn -> Notifiex.unwatch(new_pid) end)
  end
end
