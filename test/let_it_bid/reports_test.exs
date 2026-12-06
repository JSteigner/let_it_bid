defmodule LetItBid.ReportsTest do
  use LetItBid.DataCase, async: true

  import Ecto.Query

  alias LetItBid.{Accounts, Demo, Reports}
  alias LetItBid.Auctions.{Auction, Bid, Event}
  alias LetItBid.Reports.{AuctionReport, BidderReport, DailyServerStarts, History, WeeklySales}

  # A Wednesday; its week starts on Monday 2026-11-23.
  @now ~U[2026-11-25 12:00:00.000000Z]

  describe "auctions/0" do
    test "lists closed auctions with their final price, bids and bidders" do
      alice = user_fixture()
      bob = user_fixture()

      sold =
        closed_auction([starting_price_cents: 1_000], [
          {alice, 1_200, 300},
          {bob, 1_300, 250},
          {alice, 1_500, 200}
        ])

      unsold = closed_auction()
      _open = auction_fixture()

      rows = Map.new(Reports.auctions(), &{&1.id, &1})

      assert map_size(rows) == 2

      assert %AuctionReport{
               sold: true,
               starting_price_cents: 1_000,
               final_price_cents: 1_500,
               bid_count: 3,
               bidder_count: 2
             } = rows[sold.id]

      assert %AuctionReport{sold: false, final_price_cents: nil, bid_count: 0, bidder_count: 0} =
               rows[unsold.id]
    end

    test "leaves out live house listings that closed with no bids" do
      house = Demo.house_seller!()
      unbid_house = closed_auction(seller: house)
      bid_house = closed_auction([seller: house], [{user_fixture(), 1_000, 100}])
      unbid_archive = closed_auction(seller: user_fixture(email: "archive@letitbid.invalid"))
      unbid_real = closed_auction()

      ids =
        Reports.auctions()
        |> Enum.map(& &1.id)
        |> Enum.sort()

      expected = Enum.sort([bid_house.id, unbid_archive.id, unbid_real.id])

      assert ids == expected
      refute unbid_house.id in ids
    end

    test "counts a bid exactly 60 seconds before the end as last-minute, but not one at 61" do
      auction = closed_auction([], [{user_fixture(), 1_000, 61}, {user_fixture(), 1_100, 60}])

      assert [%AuctionReport{id: id, last_minute_bid_count: 1}] = Reports.auctions()
      assert id == auction.id
    end

    test "counts extensions, server starts and restarts" do
      busy = closed_auction()
      event_fixture(busy, :server_started)
      event_fixture(busy, :server_started)
      event_fixture(busy, :extended, data: %{ends_at: @now})
      quiet = closed_auction()

      rows = Map.new(Reports.auctions(), &{&1.id, &1})

      assert %AuctionReport{extension_count: 1, server_starts: 2, restarts: 1} = rows[busy.id]
      assert %AuctionReport{extension_count: 0, server_starts: 0, restarts: 0} = rows[quiet.id]
    end

    test "names each seller and their kind" do
      {:ok, demo} = Accounts.create_demo_user()

      sellers = [
        Demo.house_seller!(),
        user_fixture(email: "archive@letitbid.invalid"),
        demo,
        user_fixture(email: "maria.s@example.com")
      ]

      for seller <- sellers, do: closed_auction([seller: seller], [{user_fixture(), 1_000, 100}])

      names_and_kinds =
        Reports.auctions()
        |> Enum.map(&{&1.seller_name, &1.seller_kind})
        |> Enum.sort()

      expected =
        Enum.sort([
          {"#{demo.demo_name} (demo)", :demo},
          {"LetItBid House", :house},
          {"LetItBid House (archive)", :house},
          {"maria.s", :real}
        ])

      assert names_and_kinds == expected
    end

    test "puts each auction in its UTC week, starting Monday, newest close first" do
      sunday = closed_auction(ends_at: ~U[2026-11-29 23:59:59.999999Z])
      monday = closed_auction(ends_at: ~U[2026-11-30 00:00:00.000000Z])

      assert [
               %AuctionReport{id: monday_id, week: ~D[2026-11-30]},
               %AuctionReport{id: sunday_id, week: ~D[2026-11-23], closed_at: closed_at}
             ] = Reports.auctions()

      assert {monday_id, sunday_id} == {monday.id, sunday.id}
      assert closed_at == ~U[2026-11-29 23:59:59.999999Z]
    end
  end

  describe "weekly_sales/0" do
    test "totals each week's closed and sold auctions, sell-through, GMV and price lift" do
      bidder = user_fixture()
      closed_auction([starting_price_cents: 1_000], [{bidder, 1_500, 100}])
      closed_auction([starting_price_cents: 1_200], [{bidder, 2_400, 100}])
      closed_auction()

      closed_auction([starting_price_cents: 1_000, ends_at: DateTime.add(@now, 7, :day)], [
        {bidder, 3_000, 100}
      ])

      assert [
               %WeeklySales{week: ~D[2026-11-23], closed: 3, sold: 2, gmv_cents: 3_900} = first,
               %WeeklySales{week: ~D[2026-11-30], closed: 1, sold: 1, gmv_cents: 3_000} = second
             ] = Reports.weekly_sales()

      assert Decimal.equal?(first.sell_through, "0.6667")
      assert Decimal.equal?(first.median_price_lift, "1.75")
      assert Decimal.equal?(second.sell_through, "1")
      assert Decimal.equal?(second.median_price_lift, "3")
    end

    test "has no GMV or price lift for a week with no sales" do
      closed_auction()

      assert [%WeeklySales{closed: 1, sold: 0, gmv_cents: 0, median_price_lift: nil} = week] =
               Reports.weekly_sales()

      assert Decimal.equal?(week.sell_through, "0")
    end
  end

  describe "bidders/0" do
    test "counts each bidder's bids, auctions, wins and amount won on closed auctions" do
      alice = user_fixture(email: "alice@example.com")
      bob = user_fixture(email: "bob@example.com")
      closed_auction([], [{alice, 1_200, 300}, {bob, 1_300, 200}, {alice, 1_400, 100}])
      closed_auction([], [{alice, 1_000, 300}, {bob, 1_100, 200}])
      bid_fixture(auction_fixture(), bidder: bob)

      assert [
               %BidderReport{name: "alice", kind: :real} = alice_row,
               %BidderReport{name: "bob", kind: :real} = bob_row
             ] = Reports.bidders()

      assert %{bids: 3, auctions_bid_on: 2, wins: 1, amount_won_cents: 1_400} = alice_row
      assert %{bids: 2, auctions_bid_on: 2, wins: 1, amount_won_cents: 1_100} = bob_row
      assert Decimal.equal?(alice_row.win_rate, "0.5")
    end

    test "names house bots and demo users, never by email" do
      [bot | _others] = Demo.house_bidders!()
      {:ok, demo} = Accounts.create_demo_user()
      former = Demo.former_demo_user!()
      {:ok, nameless} = Accounts.create_demo_user()

      nameless
      |> Ecto.Changeset.change(demo_name: nil)
      |> Repo.update!()

      closed_auction([], [{demo, 1_000, 400}, {former, 1_100, 300}, {nameless, 1_200, 200}])
      closed_auction([], [{bot, 1_000, 100}])

      names_and_kinds =
        Reports.bidders()
        |> Enum.map(&{&1.name, &1.kind})
        |> Enum.sort()

      expected =
        Enum.sort([
          {"#{demo.demo_name} (demo)", :demo},
          {"Former demo user", :demo},
          {"Demo user", :demo},
          {"vinyl.vault (bot)", :house_bot}
        ])

      assert names_and_kinds == expected
    end
  end

  describe "recent_weeks/1" do
    test "returns the last weeks, the oldest of them first" do
      for weeks_ago <- 0..3 do
        closed_auction(ends_at: DateTime.add(@now, -weeks_ago * 7, :day))
      end

      weeks =
        2
        |> Reports.recent_weeks()
        |> Enum.map(& &1.week)

      assert weeks == [~D[2026-11-16], ~D[2026-11-23]]
    end

    test "returns every week when there are fewer" do
      closed_auction()

      assert [%WeeklySales{week: ~D[2026-11-23]}] = Reports.recent_weeks(8)
    end
  end

  describe "top_bidders/1" do
    test "returns the first bidders in the order of bidders/0" do
      bidders = for name <- ~w[ana ben cy], do: user_fixture(email: "#{name}@example.com")

      for {bidder, wins} <- Enum.zip(bidders, [1, 3, 2]), _win <- 1..wins do
        closed_auction([], [{bidder, 1_000, 100}])
      end

      names =
        2
        |> Reports.top_bidders()
        |> Enum.map(& &1.name)

      assert names == ["ben", "cy"]
    end
  end

  describe "server_starts_daily/0" do
    test "counts starts and restarts by day, for open auctions too" do
      first = auction_fixture()
      second = auction_fixture()
      event_fixture(first, :server_started, inserted_at: ~U[2026-11-24 10:00:00.000000Z])
      event_fixture(first, :server_started, inserted_at: ~U[2026-11-24 11:00:00.000000Z])
      event_fixture(second, :server_started, inserted_at: ~U[2026-11-25 08:00:00.000000Z])
      event_fixture(first, :server_started, inserted_at: ~U[2026-11-25 09:00:00.000000Z])

      assert [
               %DailyServerStarts{day: ~D[2026-11-24], starts: 2, restarts: 1},
               %DailyServerStarts{day: ~D[2026-11-25], starts: 2, restarts: 1}
             ] = Reports.server_starts_daily()
    end
  end

  describe "headline/1" do
    test "sums up closed auctions, GMV, bids and restarts in the last 7 days" do
      closed_auction([], [{user_fixture(), 1_000, 200}, {user_fixture(), 1_500, 100}])
      closed_auction()
      restarted = auction_fixture()

      for days_ago <- [8, 7, 6, 0] do
        at = DateTime.add(@now, -days_ago, :day)
        event_fixture(restarted, :server_started, inserted_at: at)
      end

      headline =
        @now
        |> DateTime.to_date()
        |> Reports.headline()

      assert %{closed: 2, sold: 1, gmv_cents: 1_500, restarts_last_7_days: 2} = headline
      assert Decimal.equal?(headline.sell_through, "0.5")
      assert Decimal.equal?(headline.avg_bids_per_auction, "1")
    end

    test "has no rates when nothing has closed" do
      assert Reports.headline(~D[2026-11-25]) == %{
               closed: 0,
               sold: 0,
               sell_through: nil,
               gmv_cents: 0,
               avg_bids_per_auction: nil,
               restarts_last_7_days: 0
             }
    end
  end

  # Each view's totals, checked against the raw tables over a seeded history.
  describe "reconciliation" do
    setup do
      {:ok, _counts} = History.seed(days: 14, seed: 1, now: @now)
      :ok
    end

    test "weekly GMV adds up to the winning bids" do
      gmv =
        Reports.weekly_sales()
        |> Enum.map(& &1.gmv_cents)
        |> Enum.sum()

      winning_bids =
        Auction
        |> join(:inner, [a], w in Bid, on: w.id == a.winning_bid_id)
        |> where([a], a.status == :closed)
        |> select([_a, w], sum(w.amount_cents))
        |> Repo.one()

      assert gmv > 0
      assert gmv == winning_bids
    end

    test "weekly closed and sold counts add up to the closed and sold auctions" do
      weeks = Reports.weekly_sales()

      weekly_closed =
        weeks
        |> Enum.map(& &1.closed)
        |> Enum.sum()

      weekly_sold =
        weeks
        |> Enum.map(& &1.sold)
        |> Enum.sum()

      closed =
        Auction
        |> where(status: :closed)
        |> Repo.aggregate(:count)

      sold =
        Auction
        |> where([a], a.status == :closed and not is_nil(a.winning_bid_id))
        |> Repo.aggregate(:count)

      assert weekly_closed == closed
      assert weekly_sold == sold
    end

    test "auction bid counts add up to the bids on closed auctions" do
      bid_counts =
        Reports.auctions()
        |> Enum.map(& &1.bid_count)
        |> Enum.sum()

      bids =
        Bid
        |> join(:inner, [b], a in Auction, on: a.id == b.auction_id and a.status == :closed)
        |> Repo.aggregate(:count)

      assert bid_counts > 0
      assert bid_counts == bids
    end

    test "daily restarts add up to the server starts after each auction's first" do
      restarts =
        Reports.server_starts_daily()
        |> Enum.map(& &1.restarts)
        |> Enum.sum()

      {start_count, auctions_started} =
        Event
        |> where(type: :server_started)
        |> select([e], {count(), count(e.auction_id, :distinct)})
        |> Repo.one()

      assert restarts > 0
      assert restarts == start_count - auctions_started
    end

    test "bidders' wins add up to the sold auctions" do
      wins =
        Reports.bidders()
        |> Enum.map(& &1.wins)
        |> Enum.sum()

      sold =
        Auction
        |> where([a], a.status == :closed and not is_nil(a.winning_bid_id))
        |> Repo.aggregate(:count)

      assert wins == sold
    end
  end

  # A closed auction ending at @now unless `attrs` says otherwise.
  defp closed_auction(attrs \\ [], bids \\ []) do
    attrs
    |> Keyword.put_new(:ends_at, @now)
    |> closed_auction_fixture(bids)
  end
end
