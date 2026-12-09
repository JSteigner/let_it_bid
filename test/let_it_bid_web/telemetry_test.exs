defmodule LetItBidWeb.TelemetryTest do
  # Not async: measure_auctions/0 counts every running auction server, and
  # servers need the shared sandbox.
  use LetItBid.DataCase, async: false

  alias LetItBidWeb.{MetricsHistory, Presence, Telemetry}

  setup do
    on_exit(&stop_auction_servers/0)
  end

  test "metrics/0 lists the metrics for LiveDashboard" do
    metrics = Telemetry.metrics()

    assert [_ | _] = metrics
    assert Enum.any?(metrics, &(&1.name == [:phoenix, :endpoint, :stop, :duration]))
  end

  test "metrics/0 charts the auctions: bids, rejections, extensions, closes and servers" do
    names = Enum.map(Telemetry.metrics(), & &1.name)

    for name <- auction_metric_names() do
      assert name in names
    end
  end

  test "measure_auctions/0 reports the running servers and their viewers" do
    seller = user_scope_fixture()
    watched = live_auction_fixture(seller)
    _unwatched = live_auction_fixture(seller)
    :ok = Presence.track_viewer(watched.id)

    ref = :telemetry_test.attach_event_handlers(self(), [[:let_it_bid, :auctions, :running]])
    on_exit(fn -> :telemetry.detach(ref) end)

    :ok = Telemetry.measure_auctions()

    assert_receive {[:let_it_bid, :auctions, :running], ^ref, %{servers: 2, viewers: 1}, %{}}
  end

  test "keeps a history of the dashboard metrics" do
    metric =
      Enum.find(Telemetry.metrics(), &(&1.name == [:let_it_bid, :auctions, :running, :servers]))

    _auction = live_auction_fixture(user_scope_fixture())

    :ok = Telemetry.measure_auctions()

    points = MetricsHistory.data(metric)
    assert %{measurement: 1} = List.last(points)
  end

  defp auction_metric_names do
    [
      [:let_it_bid, :auctions, :bid, :placed, :count],
      [:let_it_bid, :auctions, :bid, :placed, :amount_cents],
      [:let_it_bid, :auctions, :bid, :rejected, :count],
      [:let_it_bid, :auctions, :extended, :count],
      [:let_it_bid, :auctions, :closed, :count],
      [:let_it_bid, :auctions, :server_started, :count],
      [:let_it_bid, :auctions, :running, :servers],
      [:let_it_bid, :auctions, :running, :viewers]
    ]
  end
end
