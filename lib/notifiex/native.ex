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

  @doc """
  Start a native watcher over `paths`, sending one
  `{:notifiex_event, %Notifiex.Event{}}` message per event to `pid`.

  `debounce_ms` of `0` uses the raw watcher; a positive value coalesces events
  natively. Returns `{:ok, resource}` or `{:error, reason}`.

  `backend` selects the notify backend: `"poll"` uses the polling watcher,
  anything else (including `"recommended"`) uses the default OS backend.
  `poll_interval_ms`, when positive, sets the poll interval; it is only
  meaningful for the `"poll"` backend.

  ## Examples

      {:ok, ref} = Notifiex.Native.watch(self(), ["/tmp/dir"], true, 0, "recommended", 0)
  """
  @spec watch(
          pid(),
          [binary()],
          boolean(),
          non_neg_integer(),
          binary(),
          non_neg_integer()
        ) ::
          {:ok, reference()} | {:error, binary()}
  def watch(_pid, _paths, _recursive, _debounce_ms, _backend, _poll_interval_ms),
    do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Stop a native watcher, releasing its OS handle.

  ## Examples

      {:ok, ref} = Notifiex.Native.watch(self(), ["/tmp/dir"], true, 0, "recommended", 0)
      :ok = Notifiex.Native.unwatch(ref)
  """
  @spec unwatch(reference()) :: :ok
  def unwatch(_resource), do: :erlang.nif_error(:nif_not_loaded)
end
