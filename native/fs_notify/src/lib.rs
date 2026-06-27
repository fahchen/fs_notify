//! Rustler NIF backing `FsNotify` — wraps a notify-rs watcher (`RecommendedWatcher`
//! or `PollWatcher`, optionally behind a `notify-debouncer-full` debouncer) and
//! forwards filesystem events to an Elixir
//! process as `{:fs_notify_event, %FsNotify.Event{kind, detail, path}}` messages,
//! one message per affected path of each (debounced) notify event.
//!
//! The watcher is held inside a [`WatcherResource`]. The OS watch is stopped
//! when either the subscriber process dies (via process monitor / `down`) or
//! the resource is garbage-collected (via `Drop`).

use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::Duration;

use notify::event::{
    AccessKind, AccessMode, CreateKind, DataChange, MetadataKind, ModifyKind, RemoveKind,
    RenameMode,
};
use notify::{
    Config, Event as NotifyEvent, EventKind, PollWatcher, RecommendedWatcher, RecursiveMode,
    Watcher,
};
use notify_debouncer_full::{
    new_debouncer, new_debouncer_opt, DebounceEventResult, RecommendedCache,
};
use rustler::{Atom, Encoder, Env, LocalPid, Monitor, OwnedEnv, Resource, ResourceArc};

rustler::atoms! {
    ok,
    error,
    fs_notify_event,
    // backend selectors
    recommended,
    poll,
    // kind values
    create,
    modify,
    remove,
    access,
    // detail values
    any,
    other,
    file,
    folder,
    read,
    execute,
    write,
    size,
    content,
    access_time,
    write_time,
    permissions,
    ownership,
    extended,
    to,
    from_ = "from",
    both,
    open,
    close,
    data,
    metadata,
    name,
}

/// Structured `detail` for an event: either a bare atom or a 2-tuple of atoms,
/// faithfully mirroring notify's nested `EventKind` sub-enums.
#[derive(rustler::NifUntaggedEnum)]
enum Detail {
    /// Encodes as a bare atom.
    Simple(Atom),
    /// Encodes as a 2-tuple `{atom, atom}`.
    Pair((Atom, Atom)),
}

/// Event pushed to Elixir, encoded as the existing `%FsNotify.Event{}` struct.
/// Mirrors `notify::Event`: one struct per notify event, carrying all its paths
/// (e.g. a reconciled rename carries `[from, to]`).
#[derive(rustler::NifStruct)]
#[module = "FsNotify.Event"]
struct Event {
    kind: Atom,
    detail: Detail,
    paths: Vec<String>,
}

/// Watch options, decoded from the Elixir options map.
#[derive(rustler::NifMap)]
struct WatchOpts {
    recursive: bool,
    debounce: u64,
    backend: Atom,
    poll_interval: u64,
}

/// The live watch backend. Dropping either variant stops the OS watch + thread.
///
/// The concrete watcher/debouncer types vary by chosen backend, so they are
/// stored type-erased. `Watcher` instance methods are object-safe, so a raw
/// watcher is held as `Box<dyn Watcher + Send>`. A debouncer has no common
/// trait, so it is held as `Box<dyn Any + Send>` purely for ownership: its
/// `Drop` tears down the OS watch + background thread when the box is dropped.
///
/// The boxed values are never read — they are held purely so their `Drop` runs
/// when the resource goes away. Hence the `dead_code` allow.
#[allow(dead_code)]
enum Backend {
    Watcher(Box<dyn Watcher + Send>),
    Debouncer(Box<dyn std::any::Any + Send>),
}

/// Resource holding the live watch backend.
struct WatcherResource {
    backend: Mutex<Option<Backend>>,
}

impl WatcherResource {
    /// Take and drop the underlying backend, stopping the OS watch + thread.
    fn stop(&self) {
        if let Ok(mut guard) = self.backend.lock() {
            let _ = guard.take();
        }
    }
}

#[rustler::resource_impl]
impl Resource for WatcherResource {
    const IMPLEMENTS_DOWN: bool = true;

    /// Called when the monitored subscriber process dies: stop watching.
    fn down<'a>(&'a self, _env: Env<'a>, _pid: LocalPid, _monitor: Monitor) {
        self.stop();
    }
}

impl Drop for WatcherResource {
    fn drop(&mut self) {
        // GC fallback: on drop of the last Elixir ref, stop watching.
        self.stop();
    }
}

fn access_mode_atom(m: AccessMode) -> Atom {
    match m {
        AccessMode::Any => any(),
        AccessMode::Execute => execute(),
        AccessMode::Read => read(),
        AccessMode::Write => write(),
        AccessMode::Other => other(),
    }
}

fn data_change_atom(d: DataChange) -> Atom {
    match d {
        DataChange::Any => any(),
        DataChange::Size => size(),
        DataChange::Content => content(),
        DataChange::Other => other(),
    }
}

fn metadata_kind_atom(k: MetadataKind) -> Atom {
    match k {
        MetadataKind::Any => any(),
        MetadataKind::AccessTime => access_time(),
        MetadataKind::WriteTime => write_time(),
        MetadataKind::Permissions => permissions(),
        MetadataKind::Ownership => ownership(),
        MetadataKind::Extended => extended(),
        MetadataKind::Other => other(),
    }
}

fn rename_mode_atom(r: RenameMode) -> Atom {
    match r {
        RenameMode::Any => any(),
        RenameMode::To => to(),
        RenameMode::From => from_(),
        RenameMode::Both => both(),
        RenameMode::Other => other(),
    }
}

/// `CreateKind` and `RemoveKind` share identical variants (`Any|File|Folder|Other`);
/// both map to a bare-atom `Detail`.
fn create_remove_detail(any_: bool, file_: bool, folder_: bool) -> Detail {
    if any_ {
        Detail::Simple(any())
    } else if file_ {
        Detail::Simple(file())
    } else if folder_ {
        Detail::Simple(folder())
    } else {
        Detail::Simple(other())
    }
}

/// Map a notify `EventKind` to its `(kind_atom, Detail)` representation,
/// faithfully mirroring notify's nested sub-enums.
fn map_event_kind(ek: &EventKind) -> (Atom, Detail) {
    match ek {
        EventKind::Any => (any(), Detail::Simple(any())),
        EventKind::Other => (other(), Detail::Simple(other())),
        EventKind::Create(c) => {
            let detail = create_remove_detail(
                matches!(c, CreateKind::Any),
                matches!(c, CreateKind::File),
                matches!(c, CreateKind::Folder),
            );
            (create(), detail)
        }
        EventKind::Remove(r) => {
            let detail = create_remove_detail(
                matches!(r, RemoveKind::Any),
                matches!(r, RemoveKind::File),
                matches!(r, RemoveKind::Folder),
            );
            (remove(), detail)
        }
        EventKind::Access(a) => {
            let detail = match a {
                AccessKind::Any => Detail::Simple(any()),
                AccessKind::Read => Detail::Simple(read()),
                AccessKind::Other => Detail::Simple(other()),
                AccessKind::Open(m) => Detail::Pair((open(), access_mode_atom(*m))),
                AccessKind::Close(m) => Detail::Pair((close(), access_mode_atom(*m))),
            };
            (access(), detail)
        }
        EventKind::Modify(m) => {
            let detail = match m {
                ModifyKind::Any => Detail::Simple(any()),
                ModifyKind::Other => Detail::Simple(other()),
                ModifyKind::Data(d) => Detail::Pair((data(), data_change_atom(*d))),
                ModifyKind::Metadata(k) => Detail::Pair((metadata(), metadata_kind_atom(*k))),
                ModifyKind::Name(r) => Detail::Pair((name(), rename_mode_atom(*r))),
            };
            (modify(), detail)
        }
    }
}

/// True when `event` should be forwarded under the current `filter_roots`.
///
/// `None` (recursive mode) always forwards. `Some(roots)` (non-recursive)
/// forwards only events with a path whose parent is one of the watched roots,
/// since macOS FSEvents is inherently recursive.
fn should_forward(filter_roots: &Option<Vec<PathBuf>>, event: &NotifyEvent) -> bool {
    match filter_roots {
        None => true,
        Some(roots) => event.paths.iter().any(|p| {
            p.parent()
                .is_some_and(|parent| roots.iter().any(|r| r.as_path() == parent))
        }),
    }
}

/// Send one `{:fs_notify_event, %Event{}}` message mirroring `event` (all paths).
/// Shared by both the raw and debounced handlers.
fn forward_event(pid: &LocalPid, filter_roots: &Option<Vec<PathBuf>>, event: &NotifyEvent) {
    if !should_forward(filter_roots, event) {
        return;
    }

    let (kind, detail) = map_event_kind(&event.kind);
    let ev = Event {
        kind,
        detail,
        paths: event
            .paths
            .iter()
            .map(|p| p.to_string_lossy().into_owned())
            .collect(),
    };

    let mut msg_env = OwnedEnv::new();
    let _ = msg_env.send_and_clear(pid, |env| (fs_notify_event(), ev).encode(env));
}

/// Selected notify backend: the default OS backend or the polling watcher.
enum BackendKind {
    Recommended,
    Poll,
}

/// Build the `notify::Config` for a watcher. `poll_interval_ms` is only
/// meaningful for the poll backend: when `> 0` it sets the poll interval,
/// otherwise the default config is used.
fn watcher_config(poll_interval_ms: u64) -> Config {
    if poll_interval_ms > 0 {
        Config::default().with_poll_interval(Duration::from_millis(poll_interval_ms))
    } else {
        Config::default()
    }
}

/// Build the raw (non-debounced) event handler shared by both watcher backends.
/// `RecommendedWatcher::new` and `PollWatcher::new` take the same
/// `EventHandler` closure type, so the same handler shape works for both.
fn raw_handler(
    pid: LocalPid,
    filter_roots: Option<Vec<PathBuf>>,
) -> impl Fn(notify::Result<NotifyEvent>) + Send + 'static {
    move |res: notify::Result<NotifyEvent>| {
        let Ok(event) = res else {
            return;
        };
        forward_event(&pid, &filter_roots, &event);
    }
}

/// Build the debounced event handler shared by both debouncer backends.
fn debounce_handler(
    pid: LocalPid,
    filter_roots: Option<Vec<PathBuf>>,
) -> impl Fn(DebounceEventResult) + Send + 'static {
    move |result: DebounceEventResult| {
        let Ok(events) = result else {
            return;
        };
        for event in &events {
            forward_event(&pid, &filter_roots, &event.event);
        }
    }
}

/// Create a watcher over `paths`, sending one `{:fs_notify_event, %FsNotify.Event{}}`
/// message per (debounced) event to `pid`.
///
/// Returns `{:ok, resource}` or `{:error, reason}`. With `recursive = false`,
/// events are filtered to those whose parent is one of the watched dirs
/// (macOS FSEvents is inherently recursive).
///
/// `backend` selects the notify backend: `:poll` uses the polling
/// `PollWatcher`, anything else (including `:recommended`) uses the default OS
/// backend. `poll_interval_ms`, when `> 0`, sets the poll interval and is only
/// meaningful for the poll backend.
///
/// When `debounce_ms == 0` a raw watcher is used. When `debounce_ms > 0` a
/// `notify-debouncer-full` debouncer coalesces events over the given window
/// before they are forwarded.
#[rustler::nif]
fn watch<'a>(
    env: Env<'a>,
    pid: LocalPid,
    paths: Vec<String>,
    opts: WatchOpts,
) -> rustler::Term<'a> {
    let WatchOpts {
        recursive,
        debounce: debounce_ms,
        backend,
        poll_interval: poll_interval_ms,
    } = opts;

    // FSEvents on macOS is inherently recursive; for NonRecursive we filter in
    // the callback so only events whose path's parent is a watched dir pass.
    let filter_roots: Option<Vec<PathBuf>> = if recursive {
        None
    } else {
        Some(paths.iter().map(PathBuf::from).collect())
    };

    let mode = if recursive {
        RecursiveMode::Recursive
    } else {
        RecursiveMode::NonRecursive
    };

    let backend_kind = if backend == poll() {
        BackendKind::Poll
    } else {
        BackendKind::Recommended
    };

    let poll_config = watcher_config(poll_interval_ms);

    macro_rules! try_or_error {
        ($expr:expr) => {
            match $expr {
                Ok(v) => v,
                Err(e) => return (error(), e.to_string()).encode(env),
            }
        };
    }

    let backend = if debounce_ms == 0 {
        let handler = raw_handler(pid, filter_roots);

        let mut watcher: Box<dyn Watcher + Send> = match backend_kind {
            BackendKind::Poll => Box::new(try_or_error!(PollWatcher::new(handler, poll_config))),
            BackendKind::Recommended => Box::new(try_or_error!(RecommendedWatcher::new(
                handler,
                Config::default()
            ))),
        };

        for path in &paths {
            try_or_error!(watcher.watch(Path::new(path), mode));
        }

        Backend::Watcher(watcher)
    } else {
        let timeout = Duration::from_millis(debounce_ms);
        let handler = debounce_handler(pid, filter_roots);

        match backend_kind {
            BackendKind::Poll => {
                let mut debouncer = try_or_error!(new_debouncer_opt::<_, PollWatcher, _>(
                    timeout,
                    None,
                    handler,
                    RecommendedCache::new(),
                    poll_config,
                ));
                for path in &paths {
                    try_or_error!(debouncer.watch(Path::new(path), mode));
                }
                Backend::Debouncer(Box::new(debouncer))
            }
            BackendKind::Recommended => {
                let mut debouncer = try_or_error!(new_debouncer(timeout, None, handler));
                for path in &paths {
                    try_or_error!(debouncer.watch(Path::new(path), mode));
                }
                Backend::Debouncer(Box::new(debouncer))
            }
        }
    };

    let resource = ResourceArc::new(WatcherResource {
        backend: Mutex::new(Some(backend)),
    });

    // Stop the watch automatically if the subscriber process dies.
    let _ = env.monitor(&resource, &pid);

    (ok(), resource).encode(env)
}

/// Eagerly stop a watcher by dropping the underlying backend.
#[rustler::nif]
fn unwatch(resource: ResourceArc<WatcherResource>) -> Atom {
    resource.stop();
    ok()
}

rustler::init!("Elixir.FsNotify.Native");
