defmodule LetItBid.DemoTest do
  use LetItBid.DataCase, async: true

  alias LetItBid.Accounts
  alias LetItBid.Accounts.User
  alias LetItBid.Auctions
  alias LetItBid.Auctions.{Auction, Bid}
  alias LetItBid.Demo

  describe "house_email/0" do
    test "is the house account's email" do
      assert Demo.house_email() == Demo.house_seller!().email
    end
  end

  describe "house_seller!/0" do
    test "creates the confirmed house account once, then returns it" do
      house = Demo.house_seller!()

      assert house.email == "house@letitbid.invalid"
      assert house.confirmed_at
      refute house.demo
      assert Demo.house_seller!().id == house.id
    end
  end

  describe "former_demo_user!/0" do
    test "creates the confirmed placeholder once, then returns it" do
      former = Demo.former_demo_user!()

      assert former.email == "former-demo@letitbid.invalid"
      assert former.confirmed_at
      assert former.demo
      assert Demo.former_demo_user!().id == former.id
    end
  end

  describe "catalog/0" do
    test "lists the catalog's toys as auction attributes" do
      catalog = Demo.catalog()

      assert length(catalog) == 10

      assert %{
               title: "Midnight Bunny vinyl figure, 8 in",
               condition: "mint_in_box",
               starting_price_cents: 6_500,
               min_increment_cents: 500
             } = hd(catalog)
    end
  end

  describe "house_bidders!/0" do
    test "creates three confirmed, non-demo house bidders once, then returns them" do
      bidders = Demo.house_bidders!()

      assert Enum.map(bidders, & &1.email) == ~w[
               vinyl.vault@letitbid.invalid
               mint.condition@letitbid.invalid
               shelf.hunter@letitbid.invalid
             ]

      assert Enum.all?(bidders, & &1.confirmed_at)
      refute Enum.any?(bidders, & &1.demo)

      again = Demo.house_bidders!()
      assert Enum.map(again, & &1.id) == Enum.map(bidders, & &1.id)
    end
  end

  describe "house_bidder_emails/0" do
    test "lists the house bidders' emails" do
      emails = Enum.map(Demo.house_bidders!(), & &1.email)

      assert Demo.house_bidder_emails() == emails
    end
  end

  describe "display_name/1" do
    test "names the house seller" do
      assert Demo.display_name(%User{email: Demo.house_email()}) == "LetItBid House"
    end

    test "marks house bidders as bots" do
      assert Demo.display_name(%User{email: "vinyl.vault@letitbid.invalid"}) ==
               "vinyl.vault (bot)"
    end

    test "shows a demo user's fun name, marked as a demo" do
      user = %User{email: "demo-ab12@demo.letitbid.invalid", demo: true, demo_name: "Teal Otter"}

      assert Demo.display_name(user) == "Teal Otter (demo)"
    end

    test "names the placeholder for deleted demo users" do
      user = %User{email: "former-demo@letitbid.invalid", demo: true}

      assert Demo.display_name(user) == "Former demo user"
    end

    test "falls back to Demo user for a demo user with no fun name" do
      user = %User{email: "demo-ab12@demo.letitbid.invalid", demo: true}

      assert Demo.display_name(user) == "Demo user"
    end

    test "shows anyone else's email local part" do
      assert Demo.display_name(%User{email: "jane@example.com"}) == "jane"
    end
  end

  describe "counter_bid/3" do
    setup do
      %{now: DateTime.utc_now()}
    end

    test "bids the minimum when a demo user has the top bid on a house auction", %{now: now} do
      assert Demo.counter_bid(room(), 3, now) == {:bid, 1_100}
    end

    test "bids when the minimum is exactly at the cap", %{now: now} do
      assert Demo.counter_bid(room(minimum_cents: 3_000), 3, now) == {:bid, 3_000}
    end

    test "skips when the minimum is over the cap", %{now: now} do
      assert Demo.counter_bid(room(minimum_cents: 3_001), 3, now) == :skip
    end

    test "bids with exactly 5 seconds left", %{now: now} do
      ends_at = DateTime.add(now, 5_000, :millisecond)

      assert Demo.counter_bid(room(ends_at: ends_at), 3, now) == {:bid, 1_100}
    end

    test "skips in the last 5 seconds, so a demo user can win at the end", %{now: now} do
      ends_at = DateTime.add(now, 4_999, :millisecond)

      assert Demo.counter_bid(room(ends_at: ends_at), 3, now) == :skip
    end

    test "skips a closed auction", %{now: now} do
      assert Demo.counter_bid(room(status: :closed), 3, now) == :skip
    end

    test "bids on a demo user's auction", %{now: now} do
      seller = %User{email: "demo-ab12@demo.letitbid.invalid", demo: true}

      assert Demo.counter_bid(room(seller: seller), 3, now) == {:bid, 1_100}
    end

    test "skips a registered user's auction", %{now: now} do
      seller = %User{email: "someone@example.com", demo: false}

      assert Demo.counter_bid(room(seller: seller), 3, now) == :skip
    end

    test "skips when the top bidder isn't a demo user", %{now: now} do
      real_bid = %Bid{bidder: %User{demo: false}}

      assert Demo.counter_bid(room(top_bid: real_bid), 3, now) == :skip
    end

    test "skips an auction with no bids", %{now: now} do
      assert Demo.counter_bid(room(top_bid: nil), 3, now) == :skip
    end
  end

  describe "counter_bid_delay/3" do
    setup do
      tiers = [{60_000, 2_000..6_000}, {30_000, 4_000..10_000}, {0, 8_000..15_000}]

      %{tiers: tiers, now: ~U[2026-12-05 12:00:00.000000Z]}
    end

    test "waits 2-6 seconds with more than a minute left", %{tiers: tiers, now: now} do
      ends_at = DateTime.add(now, 60_001, :millisecond)

      assert Demo.counter_bid_delay(tiers, ends_at, now) == 2_000..6_000
    end

    test "waits 4-10 seconds with exactly a minute left", %{tiers: tiers, now: now} do
      ends_at = DateTime.add(now, 60_000, :millisecond)

      assert Demo.counter_bid_delay(tiers, ends_at, now) == 4_000..10_000
    end

    test "waits 4-10 seconds with just over 30 seconds left", %{tiers: tiers, now: now} do
      ends_at = DateTime.add(now, 30_001, :millisecond)

      assert Demo.counter_bid_delay(tiers, ends_at, now) == 4_000..10_000
    end

    test "waits 8-15 seconds with exactly 30 seconds left", %{tiers: tiers, now: now} do
      ends_at = DateTime.add(now, 30_000, :millisecond)

      assert Demo.counter_bid_delay(tiers, ends_at, now) == 8_000..15_000
    end

    test "uses the last tier once the auction has ended", %{tiers: tiers, now: now} do
      ends_at = DateTime.add(now, -1_000, :millisecond)

      assert Demo.counter_bid_delay(tiers, ends_at, now) == 8_000..15_000
    end
  end

  describe "delete_expired/1" do
    test "deletes closed house auctions that ended before the cutoff, with their bids" do
      house = Demo.house_seller!()
      old = auction_fixture(seller: house, status: :closed, ends_at: hours_ago(3))
      old_bid = bid_fixture(old)
      recent = auction_fixture(seller: house, status: :closed, ends_at: hours_ago(1))
      open = auction_fixture(seller: house)
      overdue_but_open = auction_fixture(seller: house, ends_at: hours_ago(3))

      assert {:ok, %{auctions: 1, users: 0}} = Demo.delete_expired(hours_ago(2))

      refute Repo.get(Auction, old.id)
      refute Repo.get(Bid, old_bid.id)
      assert Repo.get(Auction, recent.id)
      assert Repo.get(Auction, open.id)
      assert Repo.get(Auction, overdue_but_open.id)
    end

    test "deletes demo users created before the cutoff, with their closed auctions" do
      {:ok, demo} = Accounts.create_demo_user()
      closed = auction_fixture(seller: demo, status: :closed, ends_at: hours_ago(1))

      assert {:ok, %{auctions: 1, users: 1}} = Demo.delete_expired(in_a_minute())

      refute Repo.get(User, demo.id)
      refute Repo.get(Auction, closed.id)
    end

    test "keeps a demo user who still has an open auction" do
      {:ok, demo} = Accounts.create_demo_user()
      open = auction_fixture(seller: demo)

      assert {:ok, %{users: 0}} = Demo.delete_expired(in_a_minute())

      assert Repo.get(User, demo.id)
      assert Repo.get(Auction, open.id)
    end

    test "moves a deleted demo user's bids to the former demo user, keeping the winner" do
      {:ok, demo} = Accounts.create_demo_user()
      won = auction_fixture(status: :closed, ends_at: hours_ago(1))
      winning_bid = bid_fixture(won, bidder: demo)

      won =
        won
        |> change(winning_bid_id: winning_bid.id)
        |> Repo.update!()

      open_bid = bid_fixture(auction_fixture(), bidder: demo)

      assert {:ok, %{users: 1}} = Demo.delete_expired(in_a_minute())

      former_id = Demo.former_demo_user!().id
      refute Repo.get(User, demo.id)
      assert Repo.get!(Bid, winning_bid.id).bidder_id == former_id
      assert Repo.get!(Bid, open_bid.id).bidder_id == former_id
      assert Auctions.get_auction!(won.id).winning_bid_id == winning_bid.id
    end

    test "keeps real users, their auctions, and demo users newer than the cutoff" do
      real = user_fixture()
      real_auction = auction_fixture(seller: real, status: :closed, ends_at: hours_ago(5))
      {:ok, new_demo} = Accounts.create_demo_user()

      assert {:ok, %{auctions: 0, users: 0}} = Demo.delete_expired(hours_ago(1))

      assert Repo.get(User, real.id)
      assert Repo.get(Auction, real_auction.id)
      assert Repo.get(User, new_demo.id)
    end

    test "never deletes the house or the former demo user" do
      house = Demo.house_seller!()
      former = Demo.former_demo_user!()

      assert {:ok, %{users: 0}} = Demo.delete_expired(in_a_minute())

      assert Repo.get(User, house.id)
      assert Repo.get(User, former.id)
    end
  end

  defp hours_ago(hours), do: DateTime.add(DateTime.utc_now(), -hours, :hour)

  defp in_a_minute, do: DateTime.add(DateTime.utc_now(), 1, :minute)

  # A room as `Auctions.fetch_room/1` returns it: by default a house auction
  # starting at $10.00, ending in an hour, whose top bid is a demo user's,
  # with an $11.00 minimum.
  defp room(overrides \\ []) do
    in_an_hour = DateTime.add(DateTime.utc_now(), 1, :hour)

    auction = %Auction{
      status: Keyword.get(overrides, :status, :open),
      seller: Keyword.get(overrides, :seller, %User{email: Demo.house_email()}),
      starting_price_cents: 1_000,
      ends_at: Keyword.get(overrides, :ends_at, in_an_hour)
    }

    top_bid = Keyword.get(overrides, :top_bid, %Bid{bidder: %User{demo: true}})

    %{
      auction: auction,
      bids: List.wrap(top_bid),
      top_bid: top_bid,
      minimum_cents: Keyword.get(overrides, :minimum_cents, 1_100)
    }
  end
end
