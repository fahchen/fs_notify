defmodule Notifiex.NativeTest do
  use Notifiex.FsWatchCase, async: false
  @moduletag :integration

  alias Notifiex.Native

  @tag :tmp_dir
  test "creating a file in the watched dir delivers an event for it", %{tmp_dir: dir} do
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
  test "recursive:true delivers nested change; recursive:false does not", %{tmp_dir: dir} do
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

  test "watch on non-existent path returns {:error, _}" do
    assert {:error, _reason} = Native.watch(self(), ["/no/such/notifiex/path"], false, 0)
  end

  @tag :tmp_dir
  test "a debounced watcher still delivers events", %{tmp_dir: dir} do
    start_watcher([dir], true, 200)
    prefix = Path.join(dir, "d_")

    assert until_event(
             fn -> File.write!("#{prefix}#{uniq()}.txt", "x") end,
             fn e -> Enum.any?(e.paths, &String.starts_with?(&1, prefix)) end
           )
  end

  @tag :tmp_dir
  test "a single watcher delivers events for multiple watched paths", %{tmp_dir: dir} do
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
