defmodule LetItBid.AuctionsTest do
  use LetItBid.DataCase, async: true

  alias LetItBid.Accounts.{Scope, User}
  alias LetItBid.Auctions
  alias LetItBid.Auctions.{Auction, Bid, Event}

  describe "duration_options/0" do
    test "offers 5 minutes, 15 minutes, 1 hour and 1 day" do
      assert Auctions.duration_options() == [
               {"5 minutes", 5},
               {"15 minutes", 15},
               {"1 hour", 60},
               {"1 day", 1_440}
             ]
    end
  end

  describe "bidder_outcome/2" do
    setup do
      %{you: Scope.for_user(%User{id: 1}), other_bid: %Bid{bidder_id: 2}}
    end

    test "is :won when your bid won", %{you: you} do
      your_bid = %Bid{bidder_id: 1}

      assert Auctions.bidder_outcome(closed_room([your_bid]), you) == :won
    end

    test "is :lost when you bid but someone else won", %{you: you, other_bid: other_bid} do
      your_bid = %Bid{bidder_id: 1}

      assert Auctions.bidder_outcome(closed_room([other_bid, your_bid]), you) == :lost
    end

    test "is :none when you never bid", %{you: you, other_bid: other_bid} do
      assert Auctions.bidder_outcome(closed_room([other_bid]), you) == :none
    end

    test "is :none for a logged-out visitor", %{other_bid: other_bid} do
      assert Auctions.bidder_outcome(closed_room([other_bid]), nil) == :none
    end

    test "is :none while the auction is still open", %{you: you} do
      your_bid = %Bid{bidder_id: 1}
      room = %{auction: %Auction{status: :open}, bids: [your_bid], top_bid: your_bid}

      assert Auctions.bidder_outcome(room, you) == :none
    end
  end

  describe "condition_options/0" do
    test "offers the toy conditions, best first" do
      assert Auctions.condition_options() == [
               {"Mint in box", :mint_in_box},
               {"New in box", :new_in_box},
               {"Opened (complete)", :opened_complete},
               {"Loose", :loose},
               {"Damaged box", :damaged_box}
             ]
    end
  end

  describe "change_auction_form/1" do
    test "returns a changeset that validates the form" do
      changeset = Auctions.change_auction_form(%{"title" => "ab"})

      assert %{title: ["should be at least 3 character(s)"]} = errors_on(changeset)
    end
  end

  describe "create_auction_from_form/2" do
    test "returns the form's errors and creates nothing" do
      scope = user_scope_fixture()

      assert {:error, changeset} = Auctions.create_auction_from_form(scope, %{"title" => ""})
      assert %{title: ["can't be blank"]} = errors_on(changeset)
      assert Auctions.list_open_auctions() == []
    end
  end

  describe "get_auction!/1" do
    test "returns the auction" do
      %{id: id} = auction_fixture()
      assert %Auction{id: ^id} = Auctions.get_auction!(id)
    end

    test "raises for an unknown id" do
      assert_raise Ecto.NoResultsError, fn -> Auctions.get_auction!(-1) end
    end
  end

  describe "list_open_auctions/0" do
    test "returns open auctions, ending soonest first, with the seller loaded" do
      later = auction_fixture(ends_at: DateTime.add(DateTime.utc_now(), 2, :hour))
      sooner = auction_fixture(ends_at: DateTime.add(DateTime.utc_now(), 1, :hour))
      _closed = auction_fixture(status: :closed)

      assert [first, second] = Auctions.list_open_auctions()
      assert [first.id, second.id] == [sooner.id, later.id]
      assert first.seller.email
    end

    test "fills in each auction's top bid, or nil when nobody bid" do
      with_bids = auction_fixture()
      bid_fixture(with_bids, amount_cents: 1_000)
      bid_fixture(with_bids, amount_cents: 1_500)
      without_bids = auction_fixture()

      listings = Map.new(Auctions.list_open_auctions(), &{&1.id, &1.top_bid_cents})

      assert listings == %{with_bids.id => 1_500, without_bids.id => nil}
    end
  end

  describe "fetch_room/1" do
    test "returns the auction, its bids highest first, the top bid and the minimum" do
      auction = auction_fixture(starting_price_cents: 1_000, min_increment_cents: 100)
      low = bid_fixture(auction, amount_cents: 1_200)
      high = bid_fixture(auction, amount_cents: 1_500)

      assert {:ok, room} = Auctions.fetch_room(auction.id)

      assert room.auction.id == auction.id
      assert room.auction.top_bid_cents == 1_500
      assert Enum.map(room.bids, & &1.id) == [high.id, low.id]
      assert room.top_bid.id == high.id
      assert room.top_bid.bidder.email
      assert room.minimum_cents == 1_600
    end

    test "has no top bid and the starting price as minimum when nobody has bid" do
      auction = auction_fixture(starting_price_cents: 1_000)

      assert {:ok, %{bids: [], top_bid: nil, minimum_cents: 1_000}} =
               Auctions.fetch_room(auction.id)
    end

    test "returns :not_found for an unknown auction" do
      assert Auctions.fetch_room(-1) == {:error, :not_found}
    end
  end

  describe "new_bid_form/1" do
    test "prefills the amount with the minimum, in dollars" do
      changeset = Auctions.new_bid_form(1_600)

      assert Ecto.Changeset.get_field(changeset, :amount) == Decimal.new("16.00")
    end
  end

  describe "minimum_next_bid/1" do
    test "is the starting price when nobody has bid" do
      auction = auction_fixture(starting_price_cents: 1_000)
      {:ok, auction} = Auctions.fetch_auction(auction.id)

      assert Auctions.minimum_next_bid(auction) == 1_000
    end

    test "is the top bid plus the increment once someone has bid" do
      auction = auction_fixture(starting_price_cents: 1_000, min_increment_cents: 100)
      bid_fixture(auction, amount_cents: 1_500)
      {:ok, auction} = Auctions.fetch_auction(auction.id)

      assert Auctions.minimum_next_bid(auction) == 1_600
    end
  end

  describe "viewers_topic/1" do
    test "is per auction, and separate from the auction's event topic" do
      refute Auctions.viewers_topic(1) == Auctions.viewers_topic(2)
      refute Auctions.viewers_topic(1) == Auctions.topic(1)
    end
  end

  describe "change_bid_form/1" do
    test "returns a changeset that validates the amount" do
      errors =
        %{"amount" => "0"}
        |> Auctions.change_bid_form()
        |> errors_on()

      assert %{amount: ["must be greater than 0"]} = errors
    end
  end

  describe "fetch_auction/1" do
    test "returns the auction with its seller and top bid" do
      auction = auction_fixture()
      bid_fixture(auction, amount_cents: 1_200)

      assert {:ok, fetched} = Auctions.fetch_auction(auction.id)

      assert fetched.id == auction.id
      assert fetched.top_bid_cents == 1_200
      assert fetched.seller.email
    end

    test "returns closed auctions too" do
      closed = auction_fixture(status: :closed)

      assert {:ok, %Auction{status: :closed}} = Auctions.fetch_auction(closed.id)
    end

    test "returns :not_found for an unknown auction" do
      assert Auctions.fetch_auction(-1) == {:error, :not_found}
    end
  end

  describe "bid_history/1" do
    test "returns the auction's bids, highest first, with the bidder loaded" do
      auction = auction_fixture()
      low = bid_fixture(auction, amount_cents: 1_000)
      high = bid_fixture(auction, amount_cents: 1_200)
      _other_auction_bid = bid_fixture(auction_fixture())

      assert [first, second] = Auctions.bid_history(auction.id)
      assert [first.id, second.id] == [high.id, low.id]
      assert first.bidder.email
    end
  end

  describe "subscribe/1" do
    test "receives messages broadcast on the auction's topic" do
      :ok = Auctions.subscribe(42)
      Phoenix.PubSub.broadcast(LetItBid.PubSub, Auctions.topic(42), :hello)

      assert_receive :hello
    end

    test "topics are per auction" do
      refute Auctions.topic(1) == Auctions.topic(2)
    end
  end

  describe "load_state/1" do
    test "returns the state the auction server needs" do
      auction = auction_fixture(starting_price_cents: 500, min_increment_cents: 50)

      assert {:ok, state} = Auctions.load_state(auction.id)

      assert state == %{
               id: auction.id,
               status: :open,
               seller_id: auction.seller_id,
               starting_price_cents: 500,
               min_increment_cents: 50,
               ends_at: auction.ends_at,
               top_bid_id: nil,
               top_bid_cents: nil
             }
    end

    test "includes the highest bid" do
      auction = auction_fixture()
      bid_fixture(auction, amount_cents: 1_000)
      top = bid_fixture(auction, amount_cents: 1_500)

      assert {:ok, %{top_bid_id: top_id, top_bid_cents: 1_500}} = Auctions.load_state(auction.id)
      assert top_id == top.id
    end

    test "returns :not_found for an unknown auction" do
      assert Auctions.load_state(-1) == {:error, :not_found}
    end
  end

  describe "insert_bid/3" do
    test "saves the bid" do
      auction = auction_fixture()
      bidder = user_fixture()

      assert {:ok, bid} = Auctions.insert_bid(auction.id, bidder.id, 1_000)
      assert bid.amount_cents == 1_000
      assert bid.bidder_id == bidder.id
      assert [_] = Auctions.bid_history(auction.id)
    end

    test "returns a changeset for an invalid amount" do
      auction = auction_fixture()

      assert {:error, changeset} = Auctions.insert_bid(auction.id, user_fixture().id, 0)
      assert "must be greater than 0" in errors_on(changeset).amount_cents
    end

    test "records a bid_placed event" do
      auction = auction_fixture()
      bidder = user_fixture()

      {:ok, bid} = Auctions.insert_bid(auction.id, bidder.id, 1_000)

      assert [%Event{type: :bid_placed, data: data}] = Auctions.list_events(auction.id)
      assert data == %{"bid_id" => bid.id, "bidder_id" => bidder.id, "amount_cents" => 1_000}
    end

    test "records no event for a rejected bid" do
      auction = auction_fixture()

      {:error, _changeset} = Auctions.insert_bid(auction.id, user_fixture().id, 0)

      assert Auctions.list_events(auction.id) == []
    end
  end

  describe "extend/2" do
    test "saves the new end time" do
      auction = auction_fixture()
      new_ends_at = DateTime.add(auction.ends_at, 30, :second)

      assert :ok = Auctions.extend(auction.id, new_ends_at)
      assert Auctions.get_auction!(auction.id).ends_at == new_ends_at
    end

    test "records an extended event with the new end time" do
      auction = auction_fixture()
      new_ends_at = DateTime.add(auction.ends_at, 30, :second)

      :ok = Auctions.extend(auction.id, new_ends_at)

      assert [%Event{type: :extended, data: data}] = Auctions.list_events(auction.id)
      assert data == %{"ends_at" => DateTime.to_iso8601(new_ends_at)}
    end
  end

  describe "close/2" do
    test "marks the auction closed with the winning bid" do
      auction = auction_fixture()
      bid = bid_fixture(auction)

      assert {:ok, closed} = Auctions.close(auction.id, bid.id)
      assert closed.status == :closed
      assert closed.winning_bid_id == bid.id
    end

    test "records a closed event with the winning bid" do
      auction = auction_fixture()
      bid = bid_fixture(auction)

      {:ok, _closed} = Auctions.close(auction.id, bid.id)

      assert [%Event{type: :closed, data: %{"winning_bid_id" => winning_bid_id}}] =
               Auctions.list_events(auction.id)

      assert winning_bid_id == bid.id
    end

    test "closes an auction with no bids and no winner" do
      auction = auction_fixture()

      assert {:ok, %Auction{status: :closed, winning_bid_id: nil}} =
               Auctions.close(auction.id, nil)
    end
  end

  describe "record_server_start/1" do
    test "records a server_started event" do
      auction = auction_fixture()

      assert :ok = Auctions.record_server_start(auction.id)
      assert [%Event{type: :server_started}] = Auctions.list_events(auction.id)
    end
  end

  describe "list_events/1" do
    test "lists one auction's events, oldest first" do
      auction = auction_fixture()
      other = auction_fixture()
      :ok = Auctions.record_server_start(auction.id)
      {:ok, _bid} = Auctions.insert_bid(auction.id, user_fixture().id, 1_000)
      :ok = Auctions.record_server_start(other.id)

      types =
        auction.id
        |> Auctions.list_events()
        |> Enum.map(& &1.type)

      assert types == [:server_started, :bid_placed]
    end
  end

  # Async tests share the telemetry handlers, so each assertion matches its
  # own auction's id.
  describe "telemetry" do
    setup [:with_events]

    setup do
      %{auction: auction_fixture()}
    end

    test "insert_bid/3 reports the bid and its amount", %{auction: auction, ref: ref} do
      {:ok, _bid} = Auctions.insert_bid(auction.id, user_fixture().id, 1_500)

      auction_id = auction.id

      assert_receive {[:let_it_bid, :auctions, :bid, :placed], ^ref, %{amount_cents: 1_500},
                      %{auction_id: ^auction_id}}
    end

    test "insert_bid/3 reports nothing for an invalid bid", %{auction: auction, ref: ref} do
      {:error, _changeset} = Auctions.insert_bid(auction.id, user_fixture().id, 0)

      auction_id = auction.id

      refute_received {[:let_it_bid, :auctions, :bid, :placed], ^ref, _measurements,
                       %{auction_id: ^auction_id}}
    end

    test "extend/2 reports the extension", %{auction: auction, ref: ref} do
      :ok = Auctions.extend(auction.id, DateTime.add(auction.ends_at, 30, :second))

      auction_id = auction.id

      assert_receive {[:let_it_bid, :auctions, :extended], ^ref, %{count: 1},
                      %{auction_id: ^auction_id}}
    end

    test "close/2 reports whether the auction sold", %{auction: auction, ref: ref} do
      bid = bid_fixture(auction)
      unsold_id = auction_fixture().id

      {:ok, _sold} = Auctions.close(auction.id, bid.id)
      {:ok, _unsold} = Auctions.close(unsold_id, nil)

      sold_id = auction.id

      assert_receive {[:let_it_bid, :auctions, :closed], ^ref, %{count: 1},
                      %{auction_id: ^sold_id, sold: true}}

      assert_receive {[:let_it_bid, :auctions, :closed], ^ref, %{count: 1},
                      %{auction_id: ^unsold_id, sold: false}}
    end

    test "record_server_start/1 reports the start", %{auction: auction, ref: ref} do
      :ok = Auctions.record_server_start(auction.id)

      auction_id = auction.id

      assert_receive {[:let_it_bid, :auctions, :server_started], ^ref, %{count: 1},
                      %{auction_id: ^auction_id}}
    end
  end

  # A closed auction's room with these bids, highest first.
  defp closed_room(bids) do
    %{auction: %Auction{status: :closed}, bids: bids, top_bid: List.first(bids)}
  end

  # Sends this test process every auction telemetry event, as
  # {event, ref, measurements, metadata}.
  defp with_events(_context) do
    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:let_it_bid, :auctions, :bid, :placed],
        [:let_it_bid, :auctions, :extended],
        [:let_it_bid, :auctions, :closed],
        [:let_it_bid, :auctions, :server_started]
      ])

    on_exit(fn -> :telemetry.detach(ref) end)

    %{ref: ref}
  end
end
