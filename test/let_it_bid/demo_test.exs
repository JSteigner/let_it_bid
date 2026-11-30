defmodule LetItBid.DemoTest do
  use LetItBid.DataCase, async: true

  alias LetItBid.Accounts
  alias LetItBid.Accounts.User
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
      assert Repo.get!(Auction, won.id).winning_bid_id == winning_bid.id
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
end
