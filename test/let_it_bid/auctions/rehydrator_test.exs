defmodule LetItBid.Auctions.RehydratorTest do
  use LetItBid.DataCase, async: false

  import ExUnit.CaptureLog

  alias LetItBid.Auctions
  alias LetItBid.Auctions.{Auction, Rehydrator, Server}

  setup do
    on_exit(&stop_auction_servers/0)
  end

  describe "start_link/1" do
    test "is ignored when start_rehydrator is off (the test default)" do
      assert Rehydrator.start_link([]) == :ignore
    end

    test "runs at startup when start_rehydrator is on" do
      Application.put_env(:let_it_bid, :start_rehydrator, true)
      on_exit(fn -> Application.put_env(:let_it_bid, :start_rehydrator, false) end)
      auction = auction_fixture()

      pid = start_supervised!(Rehydrator)
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

      assert server_running?(auction.id)
    end
  end

  describe "run/0" do
    test "starts a server for each open auction" do
      first = auction_fixture()
      second = auction_fixture()

      assert Rehydrator.run() == :ok

      assert server_running?(first.id)
      assert server_running?(second.id)
    end

    test "closes open auctions that ended while no server was running" do
      overdue = auction_fixture(ends_at: DateTime.add(DateTime.utc_now(), -1, :minute))
      winning_bid = bid_fixture(overdue)
      :ok = Auctions.subscribe(overdue.id)

      assert Rehydrator.run() == :ok

      assert_receive {:auction_closed, %Auction{status: :closed, winning_bid_id: winner_id}}
      assert winner_id == winning_bid.id
    end

    test "waits for the database before starting servers" do
      auction = auction_fixture()
      check = flaky_database_check(2)

      {result, _log} = with_log(fn -> Rehydrator.run(check: check, interval_ms: 0) end)

      assert result == :ok
      assert_received {:database_check, 3}
      assert server_running?(auction.id)
    end

    test "leaves closed auctions alone" do
      closed = auction_fixture(status: :closed)

      assert Rehydrator.run() == :ok

      refute Server.whereis(closed.id)
    end

    # At boot, a bid can start an overdue auction's server, which closes it,
    # while run/0 is still working through the list it read.
    test "skips an auction that closed after it was listed" do
      first = auction_fixture()
      second = auction_fixture()
      after_listing(fn -> {:ok, _closed} = Auctions.close(second.id, nil) end)

      assert Rehydrator.run() == :ok

      assert server_running?(first.id)
      refute Server.whereis(second.id)
    end

    # Demo cleanup only deletes closed auctions, so this is rarer, but the
    # result is the same: nothing to start.
    test "skips an auction that was deleted after it was listed" do
      first = auction_fixture()
      second = auction_fixture()
      after_listing(fn -> Repo.delete!(second) end)

      assert Rehydrator.run() == :ok

      assert server_running?(first.id)
      refute Server.whereis(second.id)
    end
  end

  # Runs `change` once, right after this process's next query on auctions,
  # which is run/0's list of open auctions.
  defp after_listing(change) do
    test_pid = self()
    handler_id = {__MODULE__, make_ref()}

    run_once = fn _event, _measurements, metadata, _config ->
      if self() == test_pid and metadata.source == "auctions" do
        :ok = :telemetry.detach(handler_id)
        change.()
      end
    end

    :ok = :telemetry.attach(handler_id, [:let_it_bid, :repo, :query], run_once, nil)
    on_exit(fn -> :telemetry.detach(handler_id) end)
  end
end
