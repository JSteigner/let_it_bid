defmodule LetItBid.ReleaseTest do
  # Not async: like a release, seed_history/1 starts the Repo through
  # Ecto.Migrator.with_repo/2, which uses the shared sandbox connection.
  # migrate/0 and rollback/2 only hand off to Ecto.Migrator (migrate/0
  # through with_db_retries/2), so they have no tests; every deploy runs
  # migrate/0 as its release_command.
  use LetItBid.DataCase, async: false

  import ExUnit.CaptureLog

  alias LetItBid.Release
  alias LetItBid.Reports

  describe "with_db_retries/2" do
    test "calls again after a connection error, until it works" do
      calls = :counters.new(1, [])

      {result, log} =
        with_log(fn ->
          Release.with_db_retries(fn -> fail_first(calls, 2) end, attempts: 5, delay_ms: 0)
        end)

      assert result == :ok
      assert :counters.get(calls, 1) == 3
      assert log =~ "retrying"
    end

    test "raises the last connection error once the attempts run out" do
      calls = :counters.new(1, [])

      capture_log(fn ->
        assert_raise DBConnection.ConnectionError, fn ->
          Release.with_db_retries(fn -> fail_first(calls, 10) end, attempts: 3, delay_ms: 0)
        end
      end)

      assert :counters.get(calls, 1) == 3
    end

    test "raises any other error right away" do
      calls = :counters.new(1, [])

      assert_raise RuntimeError, fn ->
        Release.with_db_retries(
          fn ->
            :counters.add(calls, 1, 1)
            raise "migration bug"
          end,
          attempts: 3,
          delay_ms: 0
        )
      end

      assert :counters.get(calls, 1) == 1
    end
  end

  describe "seed_history/1" do
    test "seeds the history once" do
      assert {:ok, %{auctions: auctions, bids: _bids}} = Release.seed_history(days: 2)
      assert auctions > 0
      assert length(Reports.auctions()) == auctions

      assert Release.seed_history(days: 2) == {:error, :already_seeded}
    end
  end

  # Raises a connection error, as a sleeping database does, on the first
  # `failures` calls, then returns :ok.
  defp fail_first(calls, failures) do
    :counters.add(calls, 1, 1)

    if :counters.get(calls, 1) <= failures,
      do: raise(DBConnection.ConnectionError, "connection not available"),
      else: :ok
  end
end
