defmodule Notifiex.Event do
  @moduledoc """
  A filesystem event delivered by a watcher.

  `kind` is the coarse category; `detail` preserves the notify-rs subtype
  (e.g. `:file`, `:folder`, `:data`, `:name`, `:metadata`). Built natively and
  delivered as `{:notifiex_event, %Notifiex.Event{}}`.

  Note: notify reports different event kinds per platform, so do not rely on a
  specific `kind`/`detail` for the same operation across OSes.
  """
  use TypedStructor

  @typedoc "Coarse event category."
  @type kind :: :create | :modify | :remove | :access | :other

  typed_structor do
    field :kind, kind(), enforce: true
    field :detail, term()
    field :paths, [String.t()], default: []
  end
end
