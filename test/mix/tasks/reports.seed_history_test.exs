defmodule Mix.Tasks.Reports.SeedHistoryTest do
  # Mix.shell/1 is global, so this can't run alongside other tests.
  use LetItBid.DataCase, async: false

  alias LetItBid.Reports
  alias Mix.Tasks.Reports.SeedHistory

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "seeds the given number of days and says what it created" do
    SeedHistory.run(["--days", "2"])

    assert_received {:mix_shell, :info, [message]}
    assert message =~ ~r/^Seeded \d+ closed auctions with \d+ bids\.$/

    earliest = DateTime.add(DateTime.utc_now(), -2, :day)
    auctions = Reports.auctions()

    assert auctions != []
    assert Enum.all?(auctions, &DateTime.after?(&1.closed_at, earliest))
  end

  test "says when there's nothing to seed" do
    SeedHistory.run(["--days", "1"])
    assert_received {:mix_shell, :info, [_seeded]}

    SeedHistory.run(["--days", "1"])
    assert_received {:mix_shell, :info, ["The archive already has auctions; nothing to seed."]}
  end
end
