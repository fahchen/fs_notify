defmodule Notifiex.Native do
  @moduledoc false
  version = Mix.Project.config()[:version]

  use RustlerPrecompiled,
    otp_app: :notifiex,
    crate: "notifiex",
    base_url: "https://github.com/fahchen/notifiex/releases/download/v#{version}",
    version: version,
    # Build from source for non-prod (our repo, contributors) or when explicitly
    # asked; consumers in :prod download the precompiled NIF for their target.
    force_build: System.get_env("NOTIFIEX_BUILD") in ["1", "true"] or Mix.env() != :prod,
    nif_versions: ["2.15"]

  @typedoc """
  Options map for `watch/3`. All keys are required:

    * `:recursive` — watch subdirectories
    * `:debounce` — coalesce window in ms (`0` disables)
    * `:backend` — `"recommended"` (OS-native) or `"poll"`
    * `:poll_interval` — poll interval in ms (`0` = notify default; poll only)
  """
  @type opts :: %{
          recursive: boolean(),
          debounce: non_neg_integer(),
          backend: binary(),
          poll_interval: non_neg_integer()
        }

  @doc """
  Start a native watcher over `paths`, sending one
  `{:notifiex_event, %Notifiex.Event{}}` message per event to `pid`.

  Returns `{:ok, resource}` or `{:error, reason}`. See `t:opts/0`.

  ## Examples

      opts = %{recursive: true, debounce: 0, backend: "recommended", poll_interval: 0}
      {:ok, ref} = Notifiex.Native.watch(self(), ["/tmp/dir"], opts)
  """
  @spec watch(pid(), [binary()], opts()) :: {:ok, reference()} | {:error, binary()}
  def watch(_pid, _paths, _opts), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Stop a native watcher, releasing its OS handle.

  ## Examples

      opts = %{recursive: true, debounce: 0, backend: "recommended", poll_interval: 0}
      {:ok, ref} = Notifiex.Native.watch(self(), ["/tmp/dir"], opts)
      :ok = Notifiex.Native.unwatch(ref)
  """
  @spec unwatch(reference()) :: :ok
  def unwatch(_resource), do: :erlang.nif_error(:nif_not_loaded)
end
