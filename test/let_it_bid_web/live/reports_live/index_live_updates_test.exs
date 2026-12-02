defmodule LetItBidWeb.ReportsLive.IndexLiveUpdatesTest do
  # Broadcasts on the shared all-auctions topic, which other pages' tests
  # subscribe to.
  use LetItBidWeb.ConnCase, async: false

  alias LetItBid.Auctions
  alias LetItBid.Auctions.Bid

  test "reloads when an auction closes, but not for a bid", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/reports")
    auction = closed_auction_fixture()

    :ok = Auctions.broadcast(auction.id, {:bid_placed, %Bid{auction_id: auction.id}})
    assert has_element?(lv, "#headline-closed", "0")

    :ok = Auctions.broadcast(auction.id, {:auction_closed, auction})
    assert has_element?(lv, "#headline-closed", "1")
  end

  test "reloads the restarts when a server starts", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/reports")
    auction = auction_fixture()
    event_fixture(auction, :server_started)
    event_fixture(auction, :server_started)

    :ok = Auctions.broadcast(auction.id, {:server_started, auction.id})

    assert has_element?(lv, "#headline-restarts", "1")
  end
end
