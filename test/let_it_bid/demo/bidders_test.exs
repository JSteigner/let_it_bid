defmodule LetItBid.Demo.BiddersTest do
  # Not async: the bidders place bids through auction servers, which need the
  # shared sandbox.
  use LetItBid.DataCase, async: false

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

  test "leaves a real user's bid alone", %{auction_id: auction_id} do
    start_bidders()

    {:ok, _bid} = Auctions.place_bid(user_scope_fixture(), auction_id, 1_000)

    assert_receive {:bid_placed, %Bid{amount_cents: 1_000}}
    refute_receive {:bid_placed, _counter_bid}, 300
  end

  test "stops once the minimum is past the cap", %{auction_id: auction_id} do
    start_bidders()
    {:ok, demo} = Accounts.create_demo_user()
    demo_scope = user_scope_fixture(demo)

    # The minimum after this bid is $30.50, over 3 x the $10.00 start.
    {:ok, _bid} = Auctions.place_bid(demo_scope, auction_id, 2_950)

    assert_receive {:bid_placed, %Bid{amount_cents: 2_950}}
    refute_receive {:bid_placed, _counter_bid}, 300
  end

  test "stays out of an auction's last 5 seconds" do
    house = Demo.house_seller!()

    auction_id =
      house
      |> Scope.for_user()
      |> live_auction_fixture(ends_at: in_ms(3_000))
      |> Map.fetch!(:id)

    :ok = Auctions.subscribe(auction_id)
    start_bidders()
    {:ok, demo} = Accounts.create_demo_user()
    demo_scope = user_scope_fixture(demo)

    # 3 seconds left is outside the test config's 500 ms anti-snipe window,
    # so the bid doesn't extend the auction past the bidders' quiet time.
    {:ok, _bid} = Auctions.place_bid(demo_scope, auction_id, 1_000)

    assert_receive {:bid_placed, %Bid{amount_cents: 1_000}}
    refute_receive {:bid_placed, _counter_bid}, 300
  end

  defp start_bidders do
    {Bidders, enabled: true, bidder_delay_ms: 0..0, max_price_multiple: 3}
    |> start_supervised!()
    |> wait_until_idle()
  end

  defp house_bidder_ids do
    Enum.map(Demo.house_bidders!(), & &1.id)
  end
end
