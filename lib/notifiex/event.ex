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

  typed_structor do
    field :kind, kind(), enforce: true
    field :detail, term()
    field :path, String.t(), enforce: true
  end
end
