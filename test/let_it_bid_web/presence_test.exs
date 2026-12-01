defmodule LetItBidWeb.PresenceTest do
  # Async is safe: each test uses its own room, with a negative id that no
  # real auction (and so no room test) can have.
  use ExUnit.Case, async: true

  alias LetItBidWeb.Presence

  describe "track_viewer/1 and viewer_count/1" do
    test "each tracked process counts as one viewer, until it stops" do
      auction_id = unused_auction_id()
      test_pid = self()

      viewer =
        spawn_link(fn ->
          :ok = Presence.track_viewer(auction_id)
          send(test_pid, :tracked)
          receive do: (:stop -> :ok)
        end)

      assert_receive :tracked
      :ok = Presence.track_viewer(auction_id)

      assert Presence.viewer_count(auction_id) == 2

      ref = Process.monitor(viewer)
      send(viewer, :stop)
      assert_receive {:DOWN, ^ref, :process, ^viewer, :normal}

      assert Presence.viewer_count(auction_id) == 1
    end

    test "subscribes the viewer to changes in who's watching" do
      :ok = Presence.track_viewer(unused_auction_id())

      assert_receive %Phoenix.Socket.Broadcast{event: "presence_diff"}
    end

    test "counts nobody in a room no one has opened" do
      assert Presence.viewer_count(unused_auction_id()) == 0
    end
  end

  defp unused_auction_id, do: -System.unique_integer([:positive])
end
