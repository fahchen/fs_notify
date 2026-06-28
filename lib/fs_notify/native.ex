defmodule FsNotify.Native do
  @moduledoc false
  version = Mix.Project.config()[:version]

  use RustlerPrecompiled,
    otp_app: :fs_notify,
    crate: "fs_notify",
    base_url: "https://github.com/fahchen/fs_notify/releases/download/v#{version}",
    version: version,
    # Build from source for non-prod (our repo, contributors) or when explicitly
    # asked; consumers in :prod download the precompiled NIF for their target.
    force_build: System.get_env("FS_NOTIFY_BUILD") in ["1", "true"] or Mix.env() != :prod,
    nif_versions: ["2.15", "2.16", "2.17"],
    # Pin to the targets the release workflow actually builds; the default set
    # includes targets we don't ship (freebsd, riscv64, arm-gnueabihf), which
    # would 404 during `rustler_precompiled.download --all`.
    targets: ~w(
      aarch64-apple-darwin
      x86_64-apple-darwin
      aarch64-unknown-linux-gnu
      x86_64-unknown-linux-gnu
      aarch64-unknown-linux-musl
      x86_64-unknown-linux-musl
      x86_64-pc-windows-gnu
      x86_64-pc-windows-msvc
    )

  @typedoc """
  Options map for `watch/3`. All keys are required:

    * `:recursive` — watch subdirectories
    * `:debounce` — coalesce window in ms (`0` disables)
    * `:backend` — `:recommended` (OS-native) or `:poll`
    * `:poll_interval` — poll interval in ms (`0` = notify default; poll only)
  """
  @type opts() :: %{
          recursive: boolean(),
          debounce: non_neg_integer(),
          backend: atom(),
          poll_interval: non_neg_integer()
        }

  @doc """
  Start a native watcher over `paths`, sending one
  `{:fs_notify_event, %FsNotify.Event{}}` message per event to `pid`.

  Returns `{:ok, resource}` or `{:error, reason}`. See `t:opts/0`.

  ## Examples

      opts = %{recursive: true, debounce: 0, backend: :recommended, poll_interval: 0}
      {:ok, ref} = FsNotify.Native.watch(self(), ["/tmp/dir"], opts)
  """
  @spec watch(pid(), [binary()], opts()) :: {:ok, reference()} | {:error, binary()}
  def watch(_pid, _paths, _opts), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Stop a native watcher, releasing its OS handle.

  ## Examples

      opts = %{recursive: true, debounce: 0, backend: :recommended, poll_interval: 0}
      {:ok, ref} = FsNotify.Native.watch(self(), ["/tmp/dir"], opts)
      :ok = FsNotify.Native.unwatch(ref)
  """
  @spec unwatch(reference()) :: :ok
  def unwatch(_resource), do: :erlang.nif_error(:nif_not_loaded)
end
