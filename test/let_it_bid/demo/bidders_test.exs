defmodule LetItBid.Demo.BiddersTest do
  # Not async: the bidders place bids through auction servers, which need the
  # shared sandbox.
  use LetItBid.DataCase, async: false

  import ExUnit.CaptureLog

  alias LetItBid.Accounts
  alias LetItBid.Accounts.Scope
  alias LetItBid.Auctions
  alias LetItBid.Auctions.Bid
  alias LetItBid.Demo
  alias LetItBid.Demo.Bidders

  setup do
    on_exit(&stop_auction_servers/0)

    house = Demo.house_seller!()

    auction_id =
      house
      |> Scope.for_user()
      |> live_auction_fixture(starting_price_cents: 1_000, min_increment_cents: 100)
      |> Map.fetch!(:id)

    :ok = Auctions.subscribe(auction_id)

    %{auction_id: auction_id}
  end

  test "returns :ignore when the bidders are turned off" do
    assert Bidders.start_link([]) == :ignore
  end

  test "outbids a demo user on a house auction with the minimum", %{auction_id: auction_id} do
    start_bidders()
    {:ok, demo} = Accounts.create_demo_user()
    demo_scope = user_scope_fixture(demo)

    {:ok, demo_bid} = Auctions.place_bid(demo_scope, auction_id, 1_000)

    demo_bid_id = demo_bid.id
    assert_receive {:bid_placed, %Bid{id: ^demo_bid_id}}
    assert_receive {:bid_placed, %Bid{amount_cents: 1_100, bidder_id: bidder_id}}, 1_000
    assert bidder_id in house_bidder_ids()
  end

  test "waits for the database before it starts bidding", %{auction_id: auction_id} do
    check = flaky_database_check(2)
    database = [check: check, interval_ms: 0]

    with_log(fn ->
      {Bidders, enabled: true, bidder_delay_ms: [{0, 0..0}], database: database}
      |> start_supervised!()
      |> wait_until_idle()
    end)

    assert_received {:database_check, 3}

    {:ok, demo} = Accounts.create_demo_user()
    demo_scope = user_scope_fixture(demo)
    {:ok, _bid} = Auctions.place_bid(demo_scope, auction_id, 1_000)

    assert_receive {:bid_placed, %Bid{amount_cents: 1_100, bidder_id: bidder_id}}, 1_000
    assert bidder_id in house_bidder_ids()
  end

  test "waits longer the closer the auction is to its end", %{auction_id: auction_id} do
    # No wait with over a minute left, a minute's wait after that.
    bidders = start_bidders([{60_000, 0..0}, {0, 60_000..60_000}])

    ending_soon_id =
      Demo.house_seller!()
      |> Scope.for_user()
      |> live_auction_fixture(ends_at: in_ms(30_000))
      |> Map.fetch!(:id)

    :ok = Auctions.subscribe(ending_soon_id)
    {:ok, demo} = Accounts.create_demo_user()
    demo_scope = user_scope_fixture(demo)

    {:ok, _bid} = Auctions.place_bid(demo_scope, auction_id, 1_000)
    {:ok, _bid} = Auctions.place_bid(demo_scope, ending_soon_id, 1_000)
    assert_receive {:bid_placed, %Bid{auction_id: ^auction_id, amount_cents: 1_000}}
    assert_receive {:bid_placed, %Bid{auction_id: ^ending_soon_id, amount_cents: 1_000}}

    assert_receive {:bid_placed, %Bid{auction_id: ^auction_id, amount_cents: 1_100}}, 1_000
    wait_until_scheduled(bidders, ending_soon_id)
    refute_received {:bid_placed, %Bid{auction_id: ^ending_soon_id}}
  end

  test "leaves a real user's bid alone", %{auction_id: auction_id} do
    bidders = start_bidders()

    {:ok, _bid} = Auctions.place_bid(user_scope_fixture(), auction_id, 1_000)

    assert_receive {:bid_placed, %Bid{amount_cents: 1_000}}
    wait_until_decided(bidders, auction_id)
    refute_received {:bid_placed, _counter_bid}
  end

  test "stops once the minimum is past the cap", %{auction_id: auction_id} do
    bidders = start_bidders()
    {:ok, demo} = Accounts.create_demo_user()
    demo_scope = user_scope_fixture(demo)

    # The minimum after this bid is $30.50, over 3 x the $10.00 start.
    {:ok, _bid} = Auctions.place_bid(demo_scope, auction_id, 2_950)

    assert_receive {:bid_placed, %Bid{amount_cents: 2_950}}
    wait_until_decided(bidders, auction_id)
    refute_received {:bid_placed, _counter_bid}
  end

  test "stays out of an auction's last 5 seconds" do
    house = Demo.house_seller!()

    auction_id =
      house
      |> Scope.for_user()
      |> live_auction_fixture(ends_at: in_ms(3_000))
      |> Map.fetch!(:id)

    :ok = Auctions.subscribe(auction_id)
    bidders = start_bidders()
    {:ok, demo} = Accounts.create_demo_user()
    demo_scope = user_scope_fixture(demo)

    # 3 seconds left is outside the test config's 500 ms anti-snipe window,
    # so the bid doesn't extend the auction past the bidders' quiet time.
    {:ok, _bid} = Auctions.place_bid(demo_scope, auction_id, 1_000)

    assert_receive {:bid_placed, %Bid{amount_cents: 1_000}}
    wait_until_decided(bidders, auction_id)
    refute_received {:bid_placed, _counter_bid}
  end

  # Traces the bidders' messages, so a test can wait for a decision instead
  # of waiting a fixed time for a counter-bid that shouldn't come.
  defp start_bidders(delay_tiers \\ [{0, 0..0}]) do
    bidders =
      {Bidders, enabled: true, bidder_delay_ms: delay_tiers, max_price_multiple: 3}
      |> start_supervised!()
      |> wait_until_idle()

    :erlang.trace(bidders, true, [:receive])
    bidders
  end

  # The bidders' timer for the auction fired and was handled. A counter-bid
  # is placed (and broadcast) inside that handler, so any counter-bid has
  # reached this process by now.
  defp wait_until_decided(bidders, auction_id) do
    assert_receive {:trace, ^bidders, :receive, {:counter_bid, ^auction_id, _ref}}, 1_000
    wait_until_idle(bidders)
  end

  # The bidders handled the bid on the auction and scheduled their timer.
  defp wait_until_scheduled(bidders, auction_id) do
    assert_receive {:trace, ^bidders, :receive, {:bid_placed, %Bid{auction_id: ^auction_id}}},
                   1_000

    wait_until_idle(bidders)
  end

  defp house_bidder_ids do
    Enum.map(Demo.house_bidders!(), & &1.id)
  end
end
