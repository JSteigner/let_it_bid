defmodule LetItBid.ReleaseTest do
  # Not async: like a release, seed_history/1 starts the Repo through
  # Ecto.Migrator.with_repo/2, which uses the shared sandbox connection.
  # migrate/0 and rollback/2 only hand off to Ecto.Migrator, so they have no
  # tests; every deploy runs migrate/0 as its release_command.
  use LetItBid.DataCase, async: false

  alias LetItBid.Release
  alias LetItBid.Reports

  describe "seed_history/1" do
    test "seeds the history once" do
      assert {:ok, %{auctions: auctions, bids: _bids}} = Release.seed_history(days: 2)
      assert auctions > 0
      assert length(Reports.auctions()) == auctions

      assert Release.seed_history(days: 2) == {:error, :already_seeded}
    end
  end
end
