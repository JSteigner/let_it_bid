defmodule LetItBidWeb.AuctionLive.ShowLiveTest do
  # Not async: these tests start auction servers, which need the shared sandbox.
  use LetItBidWeb.ConnCase, async: false

  alias Phoenix.Socket.Broadcast

  alias LetItBid.{Auctions, Demo}

  setup do
    on_exit(&stop_auction_servers/0)

    bidder = user_fixture()

    %{
      seller: user_scope_fixture(),
      bidder: bidder,
      bidder_scope: user_scope_fixture(bidder),
      watcher: user_fixture()
    }
  end

  test "a bid shows up for everyone in the room",
       %{conn: conn, seller: seller, bidder: bidder, watcher: watcher} do
    auction_id = live_auction_fixture(seller, starting_price_cents: 1_000).id
    {:ok, bidder_lv, _html} = room(conn, bidder, auction_id)
    {:ok, watcher_lv, _html} = room(conn, watcher, auction_id)

    bidder_lv
    |> form("#bid-form", bid_form: %{amount: "25.00"})
    |> render_submit()

    assert has_element?(bidder_lv, "#auction-price", "$25.00")
    assert has_element?(watcher_lv, "#auction-price", "$25.00")
    assert has_element?(watcher_lv, "#bids li[id^=bids-]", "$25.00")
    assert has_element?(watcher_lv, "#bid-minimum-button", "Bid $26.00")
  end

  test "the one-click button bids the minimum", %{conn: conn, seller: seller, bidder: bidder} do
    auction_id = live_auction_fixture(seller, starting_price_cents: 1_000).id
    {:ok, lv, _html} = room(conn, bidder, auction_id)

    lv
    |> element("#bid-minimum-button")
    |> render_click()

    assert has_element?(lv, "#auction-price", "$10.00")
    assert has_element?(lv, "#auction-price + p", "current bid")
  end

  test "a bid below the minimum says what the minimum is",
       %{conn: conn, seller: seller, bidder: bidder} do
    auction_id = live_auction_fixture(seller, starting_price_cents: 1_000).id
    {:ok, lv, _html} = room(conn, bidder, auction_id)

    lv
    |> form("#bid-form", bid_form: %{amount: "9.99"})
    |> render_submit()

    assert has_element?(lv, "#flash-error", "The minimum is now $10.00.")
  end

  # The seller never sees the bid form; this is a crafted event.
  test "turns down a seller's bid on their own auction", %{conn: conn, seller: seller} do
    auction_id = live_auction_fixture(seller).id
    {:ok, lv, _html} = room(conn, seller.user, auction_id)

    render_click(lv, "bid_minimum", %{})

    assert has_element?(lv, "#flash-error", "You can't bid on your own auction.")
    assert Auctions.bid_history(auction_id) == []
  end

  # The next two tests bid, which calls place_bid/3, so they're here and not
  # in the async show_test.exs. A bid on an open auction starts its server,
  # and a server started from an async test can't use that test's sandboxed
  # connection, so it crashes. Neither auction here gets a server (one is
  # closed, the other deleted), but that could change with the fixtures.
  test "says the auction has ended when a bid arrives after it closed",
       %{conn: conn, bidder: bidder} do
    auction = auction_fixture()
    {:ok, lv, _html} = room(conn, bidder, auction.id)

    # close/2 doesn't broadcast (the server does), so the room still shows the form.
    {:ok, _closed} = Auctions.close(auction.id, nil)

    lv
    |> form("#bid-form", bid_form: %{amount: "20.00"})
    |> render_submit()

    assert has_element?(lv, "#flash-error", "This auction has ended.")
    assert has_element?(lv, "#auction-ended")
  end

  # A closed room hides the bid form, but a stale tab can still send a bid
  # after demo cleanup has deleted the auction.
  test "sends you home when a bid arrives for a cleaned-up auction",
       %{conn: conn, bidder: bidder} do
    two_days_ago = DateTime.add(DateTime.utc_now(), -2, :day)

    auction =
      auction_fixture(seller: Demo.house_seller!(), status: :closed, ends_at: two_days_ago)

    {:ok, lv, _html} = room(conn, bidder, auction.id)

    {:ok, %{auctions: 1}} = Demo.delete_expired(DateTime.utc_now())
    result = render_click(lv, "bid_minimum", %{})

    assert {:error, {:live_redirect, %{to: "/"}}} = result

    {:ok, home, _html} = follow_redirect(result, conn)
    assert has_element?(home, "#flash-error", "That auction doesn't exist.")
  end

  # Only the extension event, without a bid: a bid's refresh re-reads ends_at
  # from Postgres and would hide a broken extension handler.
  test "an anti-snipe extension moves the countdown",
       %{conn: conn, seller: seller, bidder: bidder} do
    auction_id = live_auction_fixture(seller).id
    {:ok, lv, _html} = room(conn, bidder, auction_id)
    ends_at = in_ms(:timer.hours(2))

    :ok = Auctions.broadcast(auction_id, {:auction_extended, auction_id, ends_at})

    assert has_element?(
             lv,
             ~s|#auction-countdown[data-ends-at="#{DateTime.to_iso8601(ends_at)}"]|
           )
  end

  test "the room shows the winner when the auction closes",
       %{conn: conn, seller: seller, bidder_scope: bidder_scope, watcher: watcher} do
    freeze_clock()
    auction_id = live_auction_fixture(seller, ends_at: in_ms(800)).id
    :ok = Auctions.subscribe(auction_id)
    {:ok, lv, _html} = room(conn, watcher, auction_id)
    {:ok, _bid} = Auctions.place_bid(bidder_scope, auction_id, 1_200)

    :ok = advance_clock(800)
    assert_receive {:auction_closed, _auction}

    assert has_element?(lv, "#auction-result", "Sold for $12.00")
    assert has_element?(lv, "#auction-ended")
    refute has_element?(lv, "#bid-form")
  end

  test "tells the winner and the other bidders how it went, as it closes",
       %{conn: conn, seller: seller, bidder: bidder, bidder_scope: bidder_scope, watcher: watcher} do
    winner = user_fixture()
    winner_scope = user_scope_fixture(winner)
    freeze_clock()
    auction_id = live_auction_fixture(seller, ends_at: in_ms(800)).id
    :ok = Auctions.subscribe(auction_id)
    {:ok, winner_lv, _html} = room(conn, winner, auction_id)
    {:ok, loser_lv, _html} = room(conn, bidder, auction_id)
    {:ok, watcher_lv, _html} = room(conn, watcher, auction_id)

    {:ok, _bid} = Auctions.place_bid(bidder_scope, auction_id, 1_000)
    {:ok, _bid} = Auctions.place_bid(winner_scope, auction_id, 1_100)

    :ok = advance_clock(800)
    assert_receive {:auction_closed, _auction}

    assert has_element?(winner_lv, "#flash-success", "Hooray you won!")

    assert has_element?(
             loser_lv,
             "#flash-error",
             "Uh oh, looks like you lost, better luck next time"
           )

    refute has_element?(watcher_lv, "#flash-success")
    refute has_element?(watcher_lv, "#flash-error")
  end

  test "the restart banner can be dismissed", %{conn: conn, seller: seller, bidder: bidder} do
    auction_id = started_auction_id(seller)
    :ok = Auctions.subscribe(auction_id)
    {:ok, lv, _html} = room(conn, bidder, auction_id)

    lv
    |> element("#crash-button")
    |> render_click()

    assert_receive {:server_started, ^auction_id}
    assert has_element?(lv, "#restart-banner")

    lv
    |> element("#restart-dismiss")
    |> render_click()

    refute has_element?(lv, "#restart-banner")
  end

  test "the restart banner hides itself after a while",
       %{conn: conn, seller: seller, bidder: bidder} do
    auction_id = started_auction_id(seller)
    :ok = Auctions.subscribe(auction_id)
    {:ok, lv, _html} = room(conn, bidder, auction_id)
    :erlang.trace(lv.pid, true, [:receive])

    lv
    |> element("#crash-button")
    |> render_click()

    assert_receive {:server_started, ^auction_id}
    assert has_element?(lv, "#restart-banner")

    # restart_banner_ms is 100 in config/test.exs.
    assert_receive {:trace, _pid, :receive, {:hide_restart_banner, _ref}}, 2_000
    refute has_element?(lv, "#restart-banner")
  end

  # The clock is frozen, so the banner's timers (100 ms in config/test.exs)
  # fire only when the test moves it.
  test "a second crash starts the restart banner's time over",
       %{conn: conn, seller: seller, bidder: bidder} do
    freeze_clock()
    auction_id = started_auction_id(seller)
    {:ok, lv, _html} = room(conn, bidder, auction_id)
    :erlang.trace(lv.pid, true, [:receive])

    crash_and_show_banner(lv, auction_id)
    :ok = advance_clock(60)
    crash_and_show_banner(lv, auction_id)

    # 100 ms after the first crash: its timer fires, but it's stale now.
    :ok = advance_clock(60)
    assert has_element?(lv, "#restart-banner")

    # 100 ms after the second crash.
    :ok = advance_clock(40)
    refute has_element?(lv, "#restart-banner")
  end

  test "crashing the auction shows the restart banner, with the same price",
       %{conn: conn, seller: seller, bidder: bidder, bidder_scope: bidder_scope} do
    auction_id = live_auction_fixture(seller).id
    {:ok, _bid} = Auctions.place_bid(bidder_scope, auction_id, 1_500)
    :ok = Auctions.subscribe(auction_id)
    {:ok, lv, _html} = room(conn, bidder, auction_id)

    lv
    |> element("#crash-button")
    |> render_click()

    assert_receive {:server_started, ^auction_id}
    assert has_element?(lv, "#restart-banner")
    assert has_element?(lv, "#auction-price", "$15.00")
  end

  test "the viewer count follows people joining and leaving",
       %{conn: conn, seller: seller, bidder: bidder, watcher: watcher} do
    auction_id = live_auction_fixture(seller).id

    :ok =
      auction_id
      |> Auctions.viewers_topic()
      |> LetItBidWeb.Endpoint.subscribe()

    {:ok, lv, _html} = room(conn, bidder, auction_id)
    assert_receive %Broadcast{event: "presence_diff"}
    assert has_element?(lv, "#auction-viewers", "1 watching")

    {:ok, other, _html} = room(conn, watcher, auction_id)
    assert_receive %Broadcast{event: "presence_diff"}
    assert has_element?(lv, "#auction-viewers", "2 watching")

    GenServer.stop(other.pid)
    assert_receive %Broadcast{event: "presence_diff"}
    assert has_element?(lv, "#auction-viewers", "1 watching")
  end

  # A live auction whose server has finished starting, so its startup
  # {:server_started, id} broadcast can't be mistaken for a restart.
  defp started_auction_id(seller) do
    auction_id = live_auction_fixture(seller).id
    {:ok, pid} = Auctions.ensure_server_started(auction_id)
    _state = :sys.get_state(pid)
    auction_id
  end

  # Waits until the room has handled the restart and shown the banner, so the
  # banner's timer is set before the test moves the clock. The room's pid
  # must be traced for :receive.
  defp crash_and_show_banner(lv, auction_id) do
    lv
    |> element("#crash-button")
    |> render_click()

    assert_receive {:trace, _pid, :receive, {:server_started, ^auction_id}}
    assert has_element?(lv, "#restart-banner")
  end

  defp room(conn, user, auction_id) do
    conn
    |> log_in_user(user)
    |> live(~p"/auctions/#{auction_id}")
  end
end
