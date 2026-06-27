//! Rustler NIF backing `Notifiex` — wraps a notify-rs `RecommendedWatcher` and
//! forwards filesystem events to an Elixir process as
//! `{:notifiex_raw, %{kind, detail, paths}}` messages.
//!
//! The watcher is held inside a [`WatcherResource`]; dropping that resource
//! (when the owning Elixir process is garbage-collected) stops the OS watch.

use std::path::{Path, PathBuf};
use std::sync::Mutex;

use notify::event::{CreateKind, ModifyKind, RemoveKind};
use notify::{Config, Event, EventKind, RecommendedWatcher, RecursiveMode, Watcher};
use rustler::{Encoder, Env, LocalPid, OwnedEnv, Resource, ResourceArc, Term};

rustler::atoms! {
    ok,
    error,
    notifiex_raw,
    // map keys
    kind,
    detail,
    paths,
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

/// Resource holding the live watcher. Dropping it stops the OS watch + thread.
struct WatcherResource {
    watcher: Mutex<Option<RecommendedWatcher>>,
}

#[rustler::resource_impl]
impl Resource for WatcherResource {}

impl Drop for WatcherResource {
    fn drop(&mut self) {
        // On GC of the last Elixir ref, drop the watcher to stop watching.
        if let Ok(mut guard) = self.watcher.lock() {
            let _ = guard.take();
        }
    }
}

fn kind_atom<'a>(env: Env<'a>, ek: &EventKind) -> Term<'a> {
    match ek {
        EventKind::Create(_) => create().encode(env),
        EventKind::Modify(_) => modify().encode(env),
        EventKind::Remove(_) => remove().encode(env),
        EventKind::Access(_) => access().encode(env),
        _ => other().encode(env),
    }
}

fn detail_atom<'a>(env: Env<'a>, ek: &EventKind) -> Term<'a> {
    match ek {
        EventKind::Create(CreateKind::File) => file().encode(env),
        EventKind::Create(CreateKind::Folder) => folder().encode(env),
        EventKind::Modify(ModifyKind::Data(_)) => data().encode(env),
        EventKind::Modify(ModifyKind::Name(_)) => name().encode(env),
        EventKind::Modify(ModifyKind::Metadata(_)) => metadata().encode(env),
        EventKind::Remove(RemoveKind::File) => file().encode(env),
        EventKind::Remove(RemoveKind::Folder) => folder().encode(env),
        _ => any().encode(env),
    }
}

fn encode_event<'a>(env: Env<'a>, event: &Event) -> Term<'a> {
    let path_terms: Vec<Term<'a>> = event
        .paths
        .iter()
        .map(|p| p.to_string_lossy().encode(env))
        .collect();

    let mut map = Term::map_new(env);
    map = map.map_put(kind(), kind_atom(env, &event.kind)).unwrap();
    map = map
        .map_put(detail(), detail_atom(env, &event.kind))
        .unwrap();
    map = map.map_put(paths(), path_terms.encode(env)).unwrap();
    map
}

/// Create a watcher over `paths`, sending events to `pid`.
///
/// Returns `{:ok, resource}` or `{:error, reason}`. With `recursive = false`,
/// events are filtered to those whose parent is one of the watched dirs
/// (macOS FSEvents is inherently recursive).
#[rustler::nif]
fn watcher_create<'a>(
    env: Env<'a>,
    pid: LocalPid,
    paths: Vec<String>,
    recursive: bool,
) -> Term<'a> {
    // FSEvents on macOS is inherently recursive; for NonRecursive we filter in
    // the callback so only events whose path's parent is a watched dir pass.
    let filter_roots: Option<Vec<PathBuf>> = if recursive {
        None
    } else {
        Some(paths.iter().map(PathBuf::from).collect())
    };

    let handler = move |res: notify::Result<Event>| {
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
            (notifiex_raw(), encode_event(env, &event)).encode(env)
        });
    };

    let mut watcher = match RecommendedWatcher::new(handler, Config::default()) {
        Ok(w) => w,
        Err(e) => {
            return (error(), e.to_string()).encode(env);
        }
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

    (ok(), resource).encode(env)
}

/// Eagerly stop a watcher by dropping the underlying `RecommendedWatcher`.
#[rustler::nif]
fn watcher_unwatch(resource: ResourceArc<WatcherResource>) -> rustler::Atom {
    if let Ok(mut guard) = resource.watcher.lock() {
        let _ = guard.take();
    }
    ok()
}

rustler::init!("Elixir.Notifiex.Native");
