# Changelog

All notable changes to this project are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- Events are pushed natively as `{:notifiex_event, %Notifiex.Event{}}`, one per
  notify event, mirroring notify-rs (the struct carries all `paths`; a
  reconciled rename carries `[from, to]`). Previously batched via a GenServer.
- Removed the `Notifiex.Watcher` GenServer, `Notifiex.Application`, the
  `DynamicSupervisor`, and the `:filter` option (notify has no native event
  filtering — filter in your own process). The watch is tied to the subscriber
  process and stops when it dies (native process monitor) or when the returned
  reference is garbage-collected.
- `:debounce` is now handled natively by `notify-debouncer-full` instead of a
  hand-written Elixir GenServer.

### Added

- `Notifiex.watch/2` accepts a list of paths; a single watcher can cover
  multiple directories/files.
- `:backend` option to choose the notify backend (`:recommended` or `:poll`),
  with `:poll_interval` for the polling watcher.
- `%Notifiex.Event{}` `detail` is now structured, faithfully mirroring notify's
  full `EventKind` tree (bare atoms and `{group, sub}` tuples) instead of a flat
  atom.
- Precompiled NIFs via `rustler_precompiled` — no Rust toolchain required for
  supported targets. Build from source with `NOTIFIEX_BUILD=1`.
- CI workflow to cross-compile NIFs for macOS, Linux (gnu/musl), and Windows
  across x86_64 and aarch64.

## [0.1.0]

### Added

- Native filesystem watcher backed by notify-rs via Rustler.
- `Notifiex.watch/2` and `Notifiex.unwatch/1` supervised public API.
- `Notifiex.Watcher` GenServer with per-watcher recursive mode, event-kind
  filtering, and debounce coalescing.
- `Notifiex.Event` struct with coarse `kind` plus fine-grained `detail`.
- Automatic native cleanup via Rustler resource `Drop` when the owning process
  terminates.

[Unreleased]: https://github.com/fahchen/notifiex/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/fahchen/notifiex/releases/tag/v0.1.0
