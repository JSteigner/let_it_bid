defmodule LetItBid.AuctionsAllTopicTest do
  # Not async: Auctions.broadcast/2 always publishes to the shared
  # all-auctions topic too, which reaches every subscriber, including home
  # page LiveViews mounted by async tests.
  use LetItBid.DataCase, async: false

  alias LetItBid.Auctions

  describe "broadcast/2" do
    test "reaches subscribers of that auction" do
      :ok = Auctions.subscribe(42)
      :ok = Auctions.broadcast(42, :hello)

      assert_receive :hello
    end

    test "doesn't reach subscribers of a different auction" do
      :ok = Auctions.subscribe(43)
      :ok = Auctions.broadcast(42, :hello)

      refute_receive :hello, 50
    end

    test "reaches subscribers of every auction" do
      :ok = Auctions.subscribe_all()
      :ok = Auctions.broadcast(42, :hello)

      assert_receive :hello
    end
  end
end
