//! Rustler NIF backing `Notifiex` — wraps a notify-rs `RecommendedWatcher` (or a
//! `notify-debouncer-full` debouncer) and forwards filesystem events to an Elixir
//! process as `{:notifiex_event, %Notifiex.Event{kind, detail, paths}}` messages,
//! one message per (debounced) notify event.
//!
//! The watcher is held inside a [`WatcherResource`]. The OS watch is stopped
//! when either the subscriber process dies (via process monitor / `down`) or
//! the resource is garbage-collected (via `Drop`).

use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::Duration;

use notify::event::{CreateKind, ModifyKind, RemoveKind};
use notify::{Config, Event as NotifyEvent, EventKind, RecommendedWatcher, RecursiveMode, Watcher};
use notify_debouncer_full::{new_debouncer, DebounceEventResult, Debouncer, RecommendedCache};
use rustler::{Atom, Encoder, Env, LocalPid, Monitor, OwnedEnv, Resource, ResourceArc};

rustler::atoms! {
    ok,
    error,
    notifiex_event,
    // kind values
    create,
    modify,
    remove,
    access,
    other,
    // detail values
    file,
    folder,
    data,
    name,
    metadata,
    any,
}

/// Event pushed to Elixir, encoded as the existing `%Notifiex.Event{}` struct.
#[derive(rustler::NifStruct)]
#[module = "Notifiex.Event"]
struct Event {
    kind: Atom,
    detail: Atom,
    paths: Vec<String>,
}

/// The live watch backend. Dropping either variant stops the OS watch + thread.
///
/// The inner values are never read — they are held purely so their `Drop`
/// (which tears down the OS watch + background thread) runs when the resource
/// goes away. Hence the `dead_code` allow.
#[allow(dead_code)]
enum Backend {
    Raw(RecommendedWatcher),
    Debounced(Debouncer<RecommendedWatcher, RecommendedCache>),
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

fn kind_atom(ek: &EventKind) -> Atom {
    match ek {
        EventKind::Create(_) => create(),
        EventKind::Modify(_) => modify(),
        EventKind::Remove(_) => remove(),
        EventKind::Access(_) => access(),
        _ => other(),
    }
}

fn detail_atom(ek: &EventKind) -> Atom {
    match ek {
        EventKind::Create(CreateKind::File) | EventKind::Remove(RemoveKind::File) => file(),
        EventKind::Create(CreateKind::Folder) | EventKind::Remove(RemoveKind::Folder) => folder(),
        EventKind::Modify(ModifyKind::Data(_)) => data(),
        EventKind::Modify(ModifyKind::Name(_)) => name(),
        EventKind::Modify(ModifyKind::Metadata(_)) => metadata(),
        _ => any(),
    }
}

fn build_event(event: &NotifyEvent) -> Event {
    Event {
        kind: kind_atom(&event.kind),
        detail: detail_atom(&event.kind),
        paths: event
            .paths
            .iter()
            .map(|p| p.to_string_lossy().into_owned())
            .collect(),
    }
}

/// True when `event` should be forwarded under the current `filter_roots`.
///
/// `None` (recursive mode) always forwards. `Some(roots)` (non-recursive)
/// forwards only events whose path's parent is one of the watched roots, since
/// macOS FSEvents is inherently recursive.
fn should_forward(filter_roots: &Option<Vec<PathBuf>>, event: &NotifyEvent) -> bool {
    match filter_roots {
        None => true,
        Some(roots) => event.paths.iter().any(|p| {
            p.parent()
                .is_some_and(|parent| roots.iter().any(|r| r.as_path() == parent))
        }),
    }
}

/// Filter `event` and, if it passes, send one `{:notifiex_event, %Event{}}`
/// message to `pid`. Shared by both the raw and debounced handlers.
fn forward_event(pid: &LocalPid, filter_roots: &Option<Vec<PathBuf>>, event: &NotifyEvent) {
    if !should_forward(filter_roots, event) {
        return;
    }

    let mut msg_env = OwnedEnv::new();
    let _ = msg_env.send_and_clear(pid, |env| {
        (notifiex_event(), build_event(event)).encode(env)
    });
}

/// Create a watcher over `paths`, sending one `{:notifiex_event, %Notifiex.Event{}}`
/// message per (debounced) event to `pid`.
///
/// Returns `{:ok, resource}` or `{:error, reason}`. With `recursive = false`,
/// events are filtered to those whose parent is one of the watched dirs
/// (macOS FSEvents is inherently recursive).
///
/// When `debounce_ms == 0` a raw `RecommendedWatcher` is used. When
/// `debounce_ms > 0` a `notify-debouncer-full` debouncer coalesces events over
/// the given window before they are forwarded.
#[rustler::nif]
fn watch<'a>(
    env: Env<'a>,
    pid: LocalPid,
    paths: Vec<String>,
    recursive: bool,
    debounce_ms: u64,
) -> rustler::Term<'a> {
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

    let backend = if debounce_ms == 0 {
        let handler = move |res: notify::Result<NotifyEvent>| {
            let Ok(event) = res else {
                return;
            };
            forward_event(&pid, &filter_roots, &event);
        };

        let mut watcher = match RecommendedWatcher::new(handler, Config::default()) {
            Ok(w) => w,
            Err(e) => return (error(), e.to_string()).encode(env),
        };

        for path in &paths {
            if let Err(e) = watcher.watch(Path::new(path), mode) {
                return (error(), e.to_string()).encode(env);
            }
        }

        Backend::Raw(watcher)
    } else {
        let handler = move |result: DebounceEventResult| {
            let Ok(events) = result else {
                return;
            };
            for event in &events {
                forward_event(&pid, &filter_roots, &event.event);
            }
        };

        let mut debouncer = match new_debouncer(Duration::from_millis(debounce_ms), None, handler) {
            Ok(d) => d,
            Err(e) => return (error(), e.to_string()).encode(env),
        };

        for path in &paths {
            if let Err(e) = debouncer.watch(Path::new(path), mode) {
                return (error(), e.to_string()).encode(env);
            }
        }

        Backend::Debounced(debouncer)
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

rustler::init!("Elixir.Notifiex.Native");
