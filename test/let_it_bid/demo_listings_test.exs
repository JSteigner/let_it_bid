defmodule LetItBid.DemoListingsTest do
  # Not async: ensure_listings/1 creates auctions, which start servers that
  # need the shared sandbox.
  use LetItBid.DataCase, async: false

  alias LetItBid.Demo

  setup do
    on_exit(&stop_auction_servers/0)
  end

  describe "ensure_listings/1" do
    test "creates open house auctions until the target is reached, each with a server" do
      house_id = Demo.house_seller!().id

      assert {:ok, created} = Demo.ensure_listings(3)

      assert length(created) == 3
      assert Enum.all?(created, &(&1.seller_id == house_id and &1.status == :open))
      assert Enum.all?(created, &server_running?(&1.id))
      assert {:ok, []} = Demo.ensure_listings(3)
    end

    test "only creates the missing ones, counting open house auctions but not closed ones" do
      house = Demo.house_seller!()
      _open = auction_fixture(seller: house)
      _closed = auction_fixture(seller: house, status: :closed)

      assert {:ok, created} = Demo.ensure_listings(3)
      assert length(created) == 2
    end

    test "doesn't list an item that's already open" do
      auction_fixture(seller: Demo.house_seller!(), title: "Midnight Bunny vinyl figure, 8 in")

      assert {:ok, created} = Demo.ensure_listings(100)

      assert length(created) == 9
      refute "Midnight Bunny vinyl figure, 8 in" in Enum.map(created, & &1.title)
    end

    test "every catalog item makes a valid auction, with a condition" do
      assert {:ok, created} = Demo.ensure_listings(100)
      assert length(created) == 10
      assert Enum.all?(created, & &1.condition)
    end

    test "lists different items, each ending within the configured duration" do
      before = DateTime.utc_now()

      {:ok, created} = Demo.ensure_listings(3)
      assert length(created) == 3

      titles = Enum.map(created, & &1.title)
      assert Enum.uniq(titles) == titles

      for auction <- created do
        assert DateTime.diff(auction.ends_at, before, :millisecond) in 60_000..121_000
      end
    end
  end
end
