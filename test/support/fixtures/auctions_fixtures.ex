defmodule LetItBid.AuctionsFixtures do
  @moduledoc """
  Test helpers for creating auctions and bids.

  `auction_fixture/1` and `bid_fixture/2` insert rows directly, without
  starting an auction server, so they work in async tests and can build
  states the API wouldn't allow (an auction that already ended).
  `live_auction_fixture/2` goes through `LetItBid.Auctions.create_auction/2`
  and starts a real server.
  """

  alias LetItBid.Accounts.{Scope, User}
  alias LetItBid.AccountsFixtures
  alias LetItBid.Auctions
  alias LetItBid.Auctions.{Auction, Bid, Event, Server, ServerSupervisor}
  alias LetItBid.{Clock, FakeClock, Repo}

  @doc """
  Valid attributes for a new auction (unique title, $10.00 start, $1.00
  increment, ending in an hour), with `attrs` merged over them.
  """
  @spec valid_auction_attributes(map() | keyword()) :: map()
  def valid_auction_attributes(attrs \\ %{}) do
    Enum.into(attrs, %{
      title: "#{Faker.Commerce.product_name()} #{System.unique_integer([:positive])}",
      description: Faker.Lorem.sentence(),
      starting_price_cents: 1_000,
      min_increment_cents: 100,
      ends_at: DateTime.add(DateTime.utc_now(), 1, :hour),
      condition: :new_in_box
    })
  end

  @doc """
  Inserts an auction directly, with no server, so it's safe in async tests.
  `attrs[:seller]` is the seller (default: a new user); any other attribute,
  `status` and `ends_at` included, overrides `valid_auction_attributes/1`.
  """
  @spec auction_fixture(map() | keyword()) :: Auction.t()
  def auction_fixture(attrs \\ %{}) do
    attrs = Map.new(attrs)
    seller = Map.get_lazy(attrs, :seller, fn -> AccountsFixtures.user_fixture() end)

    attrs
    |> Map.drop([:seller])
    |> valid_auction_attributes()
    |> Map.put(:seller_id, seller.id)
    |> then(&struct!(Auction, &1))
    |> Repo.insert!()
  end

  @doc """
  Inserts a bid on `auction` directly, without the auction server or the
  bid rules. `attrs`: `:bidder` (default: a new user), `:amount_cents`
  (default: the starting price) and `:inserted_at`.
  """
  @spec bid_fixture(Auction.t(), map() | keyword()) :: Bid.t()
  def bid_fixture(%Auction{} = auction, attrs \\ %{}) do
    attrs = Map.new(attrs)
    bidder = Map.get_lazy(attrs, :bidder, fn -> AccountsFixtures.user_fixture() end)

    Repo.insert!(%Bid{
      auction_id: auction.id,
      bidder_id: bidder.id,
      amount_cents: Map.get(attrs, :amount_cents, auction.starting_price_cents),
      inserted_at: Map.get(attrs, :inserted_at)
    })
  end

  @doc """
  Inserts a closed auction ending at `attrs[:ends_at]` (default: an hour
  ago), with bids given as `{bidder, amount_cents, seconds_before_the_end}`,
  and closes it through `LetItBid.Auctions.close/2`: the highest bid wins.
  """
  @spec closed_auction_fixture(keyword(), [{User.t(), pos_integer(), non_neg_integer()}]) ::
          Auction.t()
  def closed_auction_fixture(attrs \\ [], bids \\ []) do
    ends_at =
      Keyword.get_lazy(attrs, :ends_at, fn -> DateTime.add(DateTime.utc_now(), -1, :hour) end)

    auction =
      attrs
      |> Keyword.put(:ends_at, ends_at)
      |> auction_fixture()

    winning_bid_id =
      bids
      |> Enum.map(fn {bidder, amount_cents, seconds_before_end} ->
        inserted_at = DateTime.add(ends_at, -seconds_before_end)
        bid_fixture(auction, bidder: bidder, amount_cents: amount_cents, inserted_at: inserted_at)
      end)
      |> top_bid_id()

    {:ok, closed} = Auctions.close(auction.id, winning_bid_id)
    closed
  end

  @doc """
  Inserts an event for the auction directly. `attrs` can set `data` and
  `inserted_at` (default: now).
  """
  @spec event_fixture(Auction.t(), Event.type(), map() | keyword()) :: Event.t()
  def event_fixture(%Auction{} = auction, type, attrs \\ %{}) do
    attrs = Map.new(attrs)

    Repo.insert!(%Event{
      auction_id: auction.id,
      type: type,
      data: Map.get(attrs, :data, %{}),
      inserted_at: Map.get(attrs, :inserted_at)
    })
  end

  @doc """
  Creates an auction sold by `scope`'s user through
  `LetItBid.Auctions.create_auction/2`, which starts its server. Only for
  sync tests that stop servers in `on_exit` (`stop_auction_servers/0`): a
  server started from an async test queries outside its sandbox and crashes.
  """
  @spec live_auction_fixture(Scope.t(), map() | keyword()) :: Auction.t()
  def live_auction_fixture(%Scope{} = scope, attrs \\ %{}) do
    {:ok, auction} = Auctions.create_auction(scope, valid_auction_attributes(attrs))
    auction
  end

  @doc """
  A time `ms` milliseconds from now on `LetItBid.Clock`, for auctions that
  end during a test.
  """
  @spec in_ms(integer()) :: DateTime.t()
  def in_ms(ms), do: DateTime.add(Clock.now(), ms, :millisecond)

  @doc """
  Stops time for the rest of the test (see `LetItBid.FakeClock`): auction
  timers fire only when `advance_clock/1` moves the clock past them. Only
  for sync tests. Call it before creating the auctions it should cover.
  """
  @spec freeze_clock() :: pid()
  def freeze_clock, do: ExUnit.Callbacks.start_supervised!(FakeClock)

  @doc "Moves a frozen clock forward by `ms`, firing the auction timers that come due."
  @spec advance_clock(non_neg_integer()) :: :ok
  def advance_clock(ms), do: FakeClock.advance(ms)

  @doc "Whether a server is running for the auction."
  @spec server_running?(integer()) :: boolean()
  def server_running?(auction_id) do
    auction_id
    |> Server.whereis()
    |> is_pid()
  end

  @doc """
  Stops every running auction server. Call it in `on_exit` before the
  sandbox shuts down.

  Waits for each server to finish its current work first (`:sys.get_state/1`
  runs after `handle_continue`), so none is killed mid-query.
  """
  @spec stop_auction_servers() :: :ok
  def stop_auction_servers do
    for {_, pid, _, _} <- DynamicSupervisor.which_children(ServerSupervisor), is_pid(pid) do
      stop_server(pid)
    end

    :ok
  end

  defp top_bid_id([]), do: nil

  defp top_bid_id(bids) do
    bids
    |> Enum.max_by(& &1.amount_cents)
    |> Map.fetch!(:id)
  end

  defp stop_server(pid) do
    _ = :sys.get_state(pid)
    _ = DynamicSupervisor.terminate_child(ServerSupervisor, pid)
    :ok
  catch
    :exit, _already_stopped -> :ok
  end
end
