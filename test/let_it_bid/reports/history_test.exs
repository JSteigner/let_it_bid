defmodule LetItBid.Reports.HistoryTest do
  use LetItBid.DataCase, async: true

  import Ecto.Query

  alias LetItBid.Accounts.User
  alias LetItBid.Auctions.{Auction, Bid, Event}
  alias LetItBid.Reports
  alias LetItBid.Reports.History

  @now ~U[2026-11-25 12:00:00.000000Z]
  @archive_email "archive@letitbid.invalid"

  describe "seed/1" do
    test "creates closed archive auctions ending within the requested days" do
      assert {:ok, %{auctions: 15, bids: bids}} =
               History.seed(days: 5, per_day: 3..3, now: @now)

      auctions = archive_auctions()
      earliest = DateTime.add(@now, -5, :day)

      assert length(auctions) == 15
      assert bids > 0
      assert bids == Repo.aggregate(Bid, :count)
      assert Enum.all?(auctions, &(&1.status == :closed))
      assert Enum.all?(auctions, &DateTime.after?(&1.ends_at, earliest))
      assert Enum.all?(auctions, &DateTime.before?(&1.ends_at, @now))
    end

    test "defaults to 90 days of 2 to 6 auctions a day" do
      {:ok, _counts} = History.seed(now: @now)

      per_day =
        archive_auctions()
        |> Enum.frequencies_by(&days_before_now/1)
        |> Map.values()

      assert length(per_day) == 90
      assert Enum.all?(per_day, &(&1 in 2..6))
    end

    test "each sold auction goes to its highest bid, and bids climb over time" do
      {:ok, _counts} = History.seed(days: 10, now: @now)
      auctions = archive_auctions()

      for auction <- auctions do
        auction.id
        |> bids_in_order()
        |> assert_bids_climb(auction)
      end

      assert Enum.any?(auctions, &is_nil(&1.winning_bid_id))
      assert Enum.any?(auctions, &is_integer(&1.winning_bid_id))
    end

    test "records each server start, bid and close as an event, with the odd restart" do
      {:ok, %{auctions: auctions, bids: bids}} = History.seed(days: 30, now: @now)

      counts =
        Event
        |> group_by(:type)
        |> select([e], {e.type, count()})
        |> Repo.all()
        |> Map.new()

      assert %{bid_placed: ^bids, closed: ^auctions, server_started: starts} = counts
      assert starts > auctions

      for auction <- archive_auctions() do
        types =
          auction.id
          |> events_in_order()
          |> Enum.map(& &1.type)

        assert {hd(types), List.last(types)} == {:server_started, :closed}
      end
    end

    test "extends an auction for a bid in its last seconds, as the rules do" do
      {:ok, _counts} = History.seed(days: 30, now: @now)
      config = Application.fetch_env!(:let_it_bid, LetItBid.Auctions)
      extension_ms = Keyword.fetch!(config, :anti_snipe_extension_ms)
      window_ms = Keyword.fetch!(config, :anti_snipe_window_ms)

      extensions =
        Event
        |> where(type: :extended)
        |> Repo.all()

      assert extensions != []

      for %Event{auction_id: auction_id, inserted_at: bid_at, data: %{"ends_at" => iso_ends_at}} <-
            extensions do
        {:ok, ends_at, 0} = DateTime.from_iso8601(iso_ends_at)

        bid_exists? =
          Bid
          |> where(auction_id: ^auction_id, inserted_at: ^bid_at)
          |> Repo.exists?()

        assert bid_exists?
        assert ends_at == DateTime.add(bid_at, extension_ms, :millisecond)
      end

      for auction <- archive_auctions() do
        auction.id
        |> bids_in_order()
        |> assert_no_bid_left_in_window(auction, window_ms)
      end
    end

    test "has bids from collectors, house bots and the former demo user" do
      {:ok, _counts} = History.seed(days: 30, now: @now)

      kinds =
        Reports.bidders()
        |> Enum.map(& &1.kind)
        |> Enum.uniq()
        |> Enum.sort()

      assert kinds == [:demo, :house_bot, :real]
    end

    test "the same seed gives the same history, and another seed doesn't" do
      {:ok, _counts} = History.seed(days: 5, seed: 42, now: @now)
      first = fingerprint()

      delete_archive_auctions()
      {:ok, _counts} = History.seed(days: 5, seed: 42, now: @now)
      assert fingerprint() == first

      delete_archive_auctions()
      {:ok, _counts} = History.seed(days: 5, seed: 43, now: @now)
      refute fingerprint() == first
    end

    test "does nothing once the archive has auctions" do
      {:ok, _counts} = History.seed(days: 2, now: @now)
      count = Repo.aggregate(Auction, :count)

      assert History.seed(days: 2, now: @now) == {:error, :already_seeded}
      assert Repo.aggregate(Auction, :count) == count
    end

    test "leaves other users' auctions and bids alone" do
      open = auction_fixture()
      bid = bid_fixture(open)
      closed = auction_fixture(status: :closed, ends_at: DateTime.add(@now, -1, :day))

      {:ok, _counts} = History.seed(days: 2, now: @now)

      assert Repo.reload(open) == open
      assert Repo.reload(bid) == bid
      assert Repo.reload(closed) == closed
    end
  end

  defp assert_bids_climb([], auction), do: assert(is_nil(auction.winning_bid_id))

  defp assert_bids_climb(bids, auction) do
    amounts = Enum.map(bids, & &1.amount_cents)
    bidder_ids = Enum.map(bids, & &1.bidder_id)

    climbing =
      amounts
      |> Enum.uniq()
      |> Enum.sort()

    assert amounts == climbing
    assert hd(amounts) >= auction.starting_price_cents
    assert auction.winning_bid_id == List.last(bids).id
    assert bidder_ids == Enum.dedup(bidder_ids)
  end

  # Without a later extension, the last bid can't be inside the window.
  defp assert_no_bid_left_in_window([], _auction, _window_ms), do: :ok

  defp assert_no_bid_left_in_window(bids, auction, window_ms) do
    last_bid = List.last(bids)
    assert DateTime.diff(auction.ends_at, last_bid.inserted_at, :millisecond) >= window_ms
  end

  # Whole days between the auction's end and @now: 0 for the last 24 hours.
  defp days_before_now(auction) do
    @now
    |> DateTime.diff(auction.ends_at)
    |> div(86_400)
  end

  defp archive_auctions do
    Auction
    |> join(:inner, [a], s in User, on: s.id == a.seller_id)
    |> where([_a, s], s.email == @archive_email)
    |> order_by([a], [a.ends_at, a.id])
    |> Repo.all()
  end

  defp delete_archive_auctions do
    ids = Enum.map(archive_auctions(), & &1.id)

    {_count, _} =
      Auction
      |> where([a], a.id in ^ids)
      |> Repo.delete_all()

    :ok
  end

  defp bids_in_order(auction_id) do
    Bid
    |> where(auction_id: ^auction_id)
    |> order_by([:inserted_at, :id])
    |> Repo.all()
  end

  defp events_in_order(auction_id) do
    Event
    |> where(auction_id: ^auction_id)
    |> order_by([:inserted_at, :id])
    |> Repo.all()
  end

  # The history's content, without database ids that change between runs.
  defp fingerprint do
    for auction <- archive_auctions() do
      bids =
        for bid <- bids_in_order(auction.id),
            do: {bid.bidder_id, bid.amount_cents, bid.inserted_at}

      {auction.title, auction.starting_price_cents, auction.ends_at, bids}
    end
  end
end
