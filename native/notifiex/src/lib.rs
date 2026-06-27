//! Rustler NIF backing `Notifiex` — wraps a notify-rs `RecommendedWatcher` and
//! forwards filesystem events to an Elixir process as
//! `{:notifiex_event, %Notifiex.Event{kind, detail, paths}}` messages, one
//! message per notify event.
//!
//! The watcher is held inside a [`WatcherResource`]. The OS watch is stopped
//! when either the subscriber process dies (via process monitor / `down`) or
//! the resource is garbage-collected (via `Drop`).

use std::path::{Path, PathBuf};
use std::sync::Mutex;

use notify::event::{CreateKind, ModifyKind, RemoveKind};
use notify::{Config, Event as NotifyEvent, EventKind, RecommendedWatcher, RecursiveMode, Watcher};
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

/// Resource holding the live watcher. Dropping it stops the OS watch + thread.
struct WatcherResource {
    watcher: Mutex<Option<RecommendedWatcher>>,
}

impl WatcherResource {
    /// Take and drop the underlying watcher, stopping the OS watch + thread.
    fn stop(&self) {
        if let Ok(mut guard) = self.watcher.lock() {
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

/// Create a watcher over `paths`, sending one `{:notifiex_event, %Notifiex.Event{}}`
/// message per event to `pid`.
///
/// Returns `{:ok, resource}` or `{:error, reason}`. With `recursive = false`,
/// events are filtered to those whose parent is one of the watched dirs
/// (macOS FSEvents is inherently recursive).
#[rustler::nif]
fn watch<'a>(
    env: Env<'a>,
    pid: LocalPid,
    paths: Vec<String>,
    recursive: bool,
) -> rustler::Term<'a> {
    // FSEvents on macOS is inherently recursive; for NonRecursive we filter in
    // the callback so only events whose path's parent is a watched dir pass.
    let filter_roots: Option<Vec<PathBuf>> = if recursive {
        None
    } else {
        Some(paths.iter().map(PathBuf::from).collect())
    };

    let handler = move |res: notify::Result<NotifyEvent>| {
        let event = match res {
            Ok(ev) => ev,
            Err(_) => return,
        };

        let forward = match &filter_roots {
            None => true,
            Some(roots) => event.paths.iter().any(|p| {
                p.parent()
                    .is_some_and(|parent| roots.iter().any(|r| r.as_path() == parent))
            }),
        };
        if !forward {
            return;
        }

        let mut msg_env = OwnedEnv::new();
        let _ = msg_env.send_and_clear(&pid, |env| {
            (notifiex_event(), build_event(&event)).encode(env)
        });
    };

    let mut watcher = match RecommendedWatcher::new(handler, Config::default()) {
        Ok(w) => w,
        Err(e) => return (error(), e.to_string()).encode(env),
    };

    let mode = if recursive {
        RecursiveMode::Recursive
    } else {
        RecursiveMode::NonRecursive
    };

    for path in &paths {
        if let Err(e) = watcher.watch(Path::new(path), mode) {
            return (error(), e.to_string()).encode(env);
        }
    }

    let resource = ResourceArc::new(WatcherResource {
        watcher: Mutex::new(Some(watcher)),
    });

    // Stop the watch automatically if the subscriber process dies.
    let _ = env.monitor(&resource, &pid);

    (ok(), resource).encode(env)
}

/// Eagerly stop a watcher by dropping the underlying `RecommendedWatcher`.
#[rustler::nif]
fn unwatch(resource: ResourceArc<WatcherResource>) -> Atom {
    resource.stop();
    ok()
}

rustler::init!("Elixir.Notifiex.Native");
