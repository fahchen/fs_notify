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

  def watcher_create(_pid, _paths, _recursive), do: :erlang.nif_error(:nif_not_loaded)

  def watcher_unwatch(_resource), do: :erlang.nif_error(:nif_not_loaded)
end
