defmodule Notifiex.Event do
  @moduledoc """
  A filesystem event delivered by a watcher.

  One event is delivered per affected path as
  `{:notifiex_event, %Notifiex.Event{}}`.

  `kind` is the coarse category; `detail` preserves the notify-rs subtype under
  that kind (e.g. `:create`+`:file`, `:modify`+`:name` for a rename,
  `:remove`+`:folder`). Possible `detail` values: `:file`, `:folder`, `:data`,
  `:name`, `:metadata`, `:any`.

  Note: notify reports different event kinds per platform, so do not rely on a
  specific `kind`/`detail` for the same operation across OSes.
  """
  use TypedStructor

  @typedoc "Coarse event category."
  @type kind :: :create | :modify | :remove | :access | :other

  @typedoc """
  notify-rs subtype under `kind`:

    * `:file` / `:folder` — a `:create`/`:remove` of a file or directory
    * `:data` / `:metadata` — a `:modify` of contents or metadata
    * `:name` — a `:modify` rename
    * `:any` — backend reported no finer subtype
  """
  @type detail :: :file | :folder | :data | :name | :metadata | :any

  typed_structor do
    field :kind, kind(), enforce: true
    field :detail, detail(), enforce: true
    field :path, String.t(), enforce: true
  end
end
