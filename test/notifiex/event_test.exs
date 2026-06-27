defmodule Notifiex.EventTest do
  use ExUnit.Case, async: true

  alias Notifiex.Event

  doctest Notifiex.Event

  describe "from_raw/1" do
    test "T1: builds %Event{} from native raw map" do
      raw = %{kind: :create, detail: :file, paths: ["/tmp/a.txt"]}

      assert %Event{kind: :create, detail: :file, paths: ["/tmp/a.txt"]} =
               Event.from_raw(raw)
    end
  end

  describe "matches?/2" do
    test "T2: true when kind in filter list" do
      event = %Event{kind: :create, detail: :file, paths: ["/tmp/a"]}
      assert Event.matches?(event, [:create, :remove])
    end

    test "T3: false when kind excluded by filter" do
      event = %Event{kind: :modify, detail: {:data, :content}, paths: ["/tmp/a"]}
      refute Event.matches?(event, [:create, :remove])
    end

    test "T4: true when filter is :all or nil" do
      event = %Event{kind: :modify, detail: :any, paths: ["/tmp/a"]}
      assert Event.matches?(event, :all)
      assert Event.matches?(event, nil)
    end
  end
end
