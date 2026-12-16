defmodule LetItBid.Demo.KeeperTest do
  # Not async: the keeper creates auctions (servers need the shared
  # sandbox), and one test changes the demo config.
  use LetItBid.DataCase, async: false

  import ExUnit.CaptureLog

  alias LetItBid.Accounts
  alias LetItBid.Accounts.User
  alias LetItBid.Auctions
  alias LetItBid.Auctions.Auction
  alias LetItBid.Demo
  alias LetItBid.Demo.Keeper

  setup do
    on_exit(&stop_auction_servers/0)
  end

  test "returns :ignore when the keeper is turned off" do
    assert Keeper.start_link([]) == :ignore
  end

  test "fills the house listings when it starts" do
    {Keeper, enabled: true, listings: 2}
    |> start_supervised!()
    |> wait_until_idle()

    assert length(open_house_auctions()) == 2
  end

  test "waits for the database before filling the listings" do
    check = flaky_database_check(2)

    with_log(fn ->
      {Keeper, enabled: true, listings: 1, database: [check: check, interval_ms: 0]}
      |> start_supervised!()
      |> wait_until_idle()
    end)

    assert_received {:database_check, 3}
    assert length(open_house_auctions()) == 1
  end

  test "relists when a house auction closes" do
    use_short_durations()
    freeze_clock()
    :ok = Auctions.subscribe_all()

    keeper =
      {Keeper, enabled: true, listings: 1}
      |> start_supervised!()
      |> wait_until_idle()

    assert [first] = open_house_auctions()
    first_id = first.id

    # Durations are 300..400 ms here.
    :ok = advance_clock(400)
    assert_receive {:auction_closed, %Auction{id: ^first_id}}
    wait_until_idle(keeper)

    assert [replacement] = open_house_auctions()
    refute replacement.id == first_id
  end

  test "cleans up expired demo users on its schedule, every interval" do
    {:ok, old_demo} = Accounts.create_demo_user()
    {:ok, new_demo} = Accounts.create_demo_user()
    two_days_ago = DateTime.add(DateTime.utc_now(:second), -2, :day)

    {1, _} =
      User
      |> where(id: ^old_demo.id)
      |> Repo.update_all(set: [inserted_at: two_days_ago])

    keeper = start_supervised!({Keeper, enabled: true, listings: 1, cleanup_interval_ms: 20})

    :erlang.trace(keeper, true, [:receive])
    assert_receive {:trace, ^keeper, :receive, {:cleanup, _first}}, 1_000
    assert_receive {:trace, ^keeper, :receive, {:cleanup, _second}}, 1_000
    wait_until_idle(keeper)

    refute Repo.get(User, old_demo.id)
    assert Repo.get(User, new_demo.id)
  end

  test "cleans up expired demo data when it starts, before the first interval" do
    {:ok, old_demo} = Accounts.create_demo_user()

    two_days_ago =
      :second
      |> DateTime.utc_now()
      |> DateTime.add(-2, :day)

    {1, _} =
      User
      |> where(id: ^old_demo.id)
      |> Repo.update_all(set: [inserted_at: two_days_ago])

    old_house_auction =
      auction_fixture(
        seller: Demo.house_seller!(),
        status: :closed,
        ends_at: DateTime.add(DateTime.utc_now(), -2, :day)
      )

    {Keeper, enabled: true, listings: 1, cleanup_interval_ms: :timer.hours(1)}
    |> start_supervised!()
    |> wait_until_idle()

    refute Repo.get(User, old_demo.id)
    refute Repo.get(Auction, old_house_auction.id)
  end

  test "logs how much each cleanup deleted" do
    {:ok, old_demo} = Accounts.create_demo_user()

    two_days_ago =
      :second
      |> DateTime.utc_now()
      |> DateTime.add(-2, :day)

    {1, _} =
      User
      |> where(id: ^old_demo.id)
      |> Repo.update_all(set: [inserted_at: two_days_ago])

    auction_fixture(
      seller: Demo.house_seller!(),
      status: :closed,
      ends_at: DateTime.add(DateTime.utc_now(), -2, :day)
    )

    log_info()

    log =
      capture_log(fn ->
        {Keeper, enabled: true, listings: 1, cleanup_interval_ms: :timer.hours(1)}
        |> start_supervised!()
        |> wait_until_idle()
      end)

    assert log =~ "Demo cleanup deleted 1 auction(s) and 1 user(s)"
  end

  defp open_house_auctions do
    house_id = Demo.house_seller!().id

    Enum.filter(Auctions.list_open_auctions(), &(&1.seller_id == house_id))
  end

  # House auctions that end in well under a second, so one closes during the test.
  defp use_short_durations do
    original = Application.fetch_env!(:let_it_bid, Demo)
    Application.put_env(:let_it_bid, Demo, Keyword.put(original, :duration_ms, 300..400))
    on_exit(fn -> Application.put_env(:let_it_bid, Demo, original) end)
  end

  # config/test.exs logs warnings and up; the cleanup report is info.
  defp log_info do
    original = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: original) end)
  end
end
