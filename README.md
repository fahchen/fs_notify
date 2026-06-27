# Notifiex

Cross-platform filesystem watcher for Elixir, backed by
[notify-rs](https://github.com/notify-rs/notify) via
[Rustler](https://github.com/rusterlium/rustler).

Watch files and directories and receive change events as messages in your own
process. Each native watcher runs on its own OS-backed thread (FSEvents on
macOS, inotify on Linux, ReadDirectoryChangesW on Windows) and forwards events
into the BEAM.

## Features

- Native, low-overhead watching via notify-rs (no polling).
- Events delivered straight to a subscriber process as plain messages.
- Per-watcher configuration: recursive mode, event-kind filter, debounce.
- Fine-grained event kinds (`:create`, `:modify`, `:remove`, `:access`,
  `:other`) with the notify subtype preserved in `detail`.
- Automatic cleanup: when a watcher process dies, the native watcher is
  dropped and the OS handle released — no leaks, even on crash.
- Supervised lifecycle through a `DynamicSupervisor`.

## Installation

Add `notifiex` to your deps in `mix.exs`:

```elixir
def deps do
  [
    {:notifiex, "~> 0.1.0"}
  ]
end
```

Notifiex ships **precompiled NIFs** via
[`rustler_precompiled`](https://hexdocs.pm/rustler_precompiled), so a Rust
toolchain is **not** required for the supported targets (macOS / Linux /
Windows on x86_64 and aarch64). The artifact for your platform is downloaded
and verified against a checksum at compile time.

### Building from source

To compile the NIF locally instead of downloading it (e.g. an unsupported
target, or to hack on the Rust code), force a build — this needs `cargo`:

```bash
NOTIFIEX_BUILD=1 mix compile
```

You can also force a build for all `rustler_precompiled` packages with
`config :rustler_precompiled, force_build_all: true`. Non-`:prod` Mix
environments build from source by default.

## Usage

```elixir
# Start watching a directory (or a list of paths). Events go to the caller by default.
{:ok, ref} =
  Notifiex.watch("/path/to/dir",
    recursive: true,
    filter: [:create, :remove],   # only these kinds; omit or use :all for everything
    debounce: 100                 # coalesce bursts within a 100ms window (0 = off)
  )

# A single watcher can cover several paths:
{:ok, ref} = Notifiex.watch(["/path/a", "/path/b"])

# Receive events. The payload is ALWAYS a list of %Notifiex.Event{}.
receive do
  {:notifiex_event, ^ref, events} ->
    for %Notifiex.Event{kind: kind, paths: paths} <- events do
      IO.inspect({kind, paths})
    end
end

# Stop watching. Optional — the native watcher also stops automatically once the
# watcher process terminates for any reason.
Notifiex.unwatch(ref)
```

### Message shape

Events arrive as:

```elixir
{:notifiex_event, watcher_ref, [%Notifiex.Event{kind: kind, detail: detail, paths: paths}]}
```

- `watcher_ref` — the watcher pid returned by `Notifiex.watch/2`.
- `kind` — coarse category used for filtering: `:create | :modify | :remove | :access | :other`.
- `detail` — notify subtype (e.g. `:file`, `:folder`, `:data`, `:name`, `:metadata`, `:any`).
- `paths` — list of affected paths as binaries.

### Options

| Option        | Default          | Description                                              |
| ------------- | ---------------- | ------------------------------------------------------- |
| `:recursive`  | `true`           | Watch subdirectories recursively.                       |
| `:filter`     | `:all`           | `:all` or a list of kinds to keep; others are dropped.  |
| `:debounce`   | `0`              | Window in ms to coalesce bursts into one batch message. |
| `:subscriber` | calling process  | Process that receives `{:notifiex_event, ...}` messages.|

## How it works

```
notify-rs thread  --{:notifiex_raw, ...}-->  Notifiex.Watcher (GenServer)
                                                  |  map -> %Event{}, filter by kind, debounce
                                                  v
                                        subscriber  <-- {:notifiex_event, ref, [events]}
```

The native `RecommendedWatcher` is held inside a Rustler resource owned by the
`Notifiex.Watcher` GenServer. Kind mapping happens in Rust; filtering and
debounce live in Elixir (deterministic and easy to test). When all Elixir
references to the resource vanish (the GenServer stops or crashes), the
resource is garbage-collected and its `Drop` impl stops the OS watch.

## Development

```bash
mix deps.get
mix test          # runs unit + native integration tests (uses real temp dirs)
mix format
mix docs
```

## Releasing

Precompiled NIFs are cross-compiled in CI (`.github/workflows/release.yml`)
using [`philss/rustler-precompiled-action`](https://github.com/philss/rustler-precompiled-action).

1. Bump the version in `mix.exs` and `native/notifiex/Cargo.toml`, update `CHANGELOG.md`.
2. Tag and push: `git tag v0.1.0 && git push --tags`. CI builds every target and
   attaches the artifacts to the GitHub release.
3. Generate the checksum file from the published artifacts:
   ```bash
   mix rustler_precompiled.download Notifiex.Native --all --print
   ```
4. Publish to Hex (the `checksum-*.exs` file is included in the package): `mix hex.publish`.

## License

[MIT](LICENSE)
