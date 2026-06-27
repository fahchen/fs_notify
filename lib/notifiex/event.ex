defmodule Notifiex.Event do
  @moduledoc """
  A filesystem event delivered by a watcher.

  `kind` is the coarse category used for filtering; `detail` preserves the
  notify-rs subtype (e.g. `:file`, `:folder`, `{:data, :content}`, `{:name, :to}`).
  """
  use TypedStructor

  @typedoc "Coarse event category used for filtering."
  @type kind :: :create | :modify | :remove | :access | :other

  typed_structor do
    field :kind, kind(), enforce: true
    field :detail, term()
    field :paths, [String.t()], default: []
  end

  @doc """
  Build an `t:t/0` from the raw map emitted by the native watcher.

  ## Examples

      iex> Notifiex.Event.from_raw(%{kind: :create, detail: :file, paths: ["/tmp/a.txt"]})
      %Notifiex.Event{kind: :create, detail: :file, paths: ["/tmp/a.txt"]}
  """
  @spec from_raw(%{kind: atom(), detail: term(), paths: [binary()]}) :: t()
  def from_raw(%{kind: kind, detail: detail, paths: paths}) do
    %__MODULE__{kind: kind, detail: detail, paths: paths}
  end

  @doc """
  Return whether `event` passes `filter`.

  `filter` is either `:all`/`nil` (everything passes) or a list of `t:kind/0`
  values to keep.

  ## Examples

      iex> event = %Notifiex.Event{kind: :create, detail: :file, paths: ["/tmp/a"]}
      iex> Notifiex.Event.matches?(event, [:create, :remove])
      true
      iex> Notifiex.Event.matches?(event, [:modify])
      false
      iex> Notifiex.Event.matches?(event, :all)
      true
  """
  @spec matches?(t(), :all | nil | [atom()]) :: boolean()
  def matches?(_event, filter) when filter in [:all, nil], do: true
  def matches?(%__MODULE__{kind: kind}, filter) when is_list(filter), do: kind in filter
end
