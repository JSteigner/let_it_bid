defmodule LetItBid.Demo.Bidders do
  @moduledoc """
  House bidders that keep the demo lively: when someone bids on an auction
  sold by the house or a demo user, a house bidder bids the minimum a few
  seconds later, if `LetItBid.Demo.counter_bid/3` says so (only against demo
  users, up to a price cap, and never in an auction's last 5 seconds). The
  wait grows as the end nears (`LetItBid.Demo.counter_bid_delay/3`), so
  late counter-bids often fall in those last seconds and demo users win more.

  Its bids are ordinary bids: they go through the auction server, the rules
  and the events table like anyone else's.

  The application doesn't start it in the test environment
  (`config :let_it_bid, start_demo_bidders: false` in `config/test.exs`), so
  it can't bid during unrelated tests. Its own tests start it themselves by
  passing `enabled: true` to `start_link/1`.
  """

  use GenServer

  alias LetItBid.Accounts.Scope
  alias LetItBid.Auctions
  alias LetItBid.Auctions.Bid
  alias LetItBid.Demo
  alias LetItBid.Repo

  # Auction events on the all-auctions topic that don't start a counter-bid.
  @ignored_events ~w[auction_closed auction_created auction_extended server_started]a

  @doc """
  Starts the bidders, or returns `:ignore` when they're turned off.

  Options (each defaults to `config :let_it_bid, LetItBid.Demo`):
  `:enabled`, `:bidder_delay_ms` (delay tiers by time left, see
  `LetItBid.Demo.counter_bid_delay/3`), `:max_price_multiple`. Also
  `:database`, the options for `LetItBid.Repo.wait_until_ready/1`, which it
  calls before its first query (default `[]`).
  """
  @spec start_link(keyword()) :: GenServer.on_start() | :ignore
  def start_link(opts) do
    if Keyword.get(opts, :enabled, Application.get_env(:let_it_bid, :start_demo_bidders, true)) do
      GenServer.start_link(__MODULE__, opts, name: __MODULE__)
    else
      :ignore
    end
  end

  @impl true
  def init(opts) do
    config = Application.fetch_env!(:let_it_bid, Demo)

    state = %{
      delay_tiers: Keyword.get(opts, :bidder_delay_ms, config[:bidder_delay_ms]),
      max_price_multiple: Keyword.get(opts, :max_price_multiple, config[:max_price_multiple]),
      database: Keyword.get(opts, :database, []),
      bidders: [],
      bidder_ids: MapSet.new(),
      # One pending counter-bid per auction: auction_id => timer ref.
      pending: %{}
    }

    {:ok, state, {:continue, :start}}
  end

  @impl true
  def handle_continue(:start, state) do
    :ok = Repo.wait_until_ready(state.database)
    :ok = Auctions.subscribe_all()
    bidders = Demo.house_bidders!()

    bidder_ids =
      bidders
      |> Enum.map(& &1.id)
      |> MapSet.new()

    {:noreply, %{state | bidders: bidders, bidder_ids: bidder_ids}}
  end

  @impl true
  def handle_info({:bid_placed, %Bid{} = bid}, state) do
    if MapSet.member?(state.bidder_ids, bid.bidder_id),
      do: {:noreply, state},
      else: {:noreply, schedule_counter_bid(state, bid.auction_id)}
  end

  def handle_info({:counter_bid, auction_id, ref}, state) do
    current_ref = Map.get(state.pending, auction_id)
    {:noreply, fire_if_current(state, auction_id, ref, current_ref)}
  end

  def handle_info(event, state) when elem(event, 0) in @ignored_events,
    do: {:noreply, state}

  # A newer bid on the auction replaced the timer: ignore the old one.
  defp fire_if_current(state, auction_id, ref, ref) do
    :ok = counter_bid(state, auction_id)
    %{state | pending: Map.delete(state.pending, auction_id)}
  end

  defp fire_if_current(state, _auction_id, _stale_ref, _current_ref), do: state

  # Re-reads the room when the timer fires, so the decision sees bids placed
  # in the meantime. A rejected bid (someone got there first, or the auction
  # just closed) is fine: the next bid starts a new timer.
  defp counter_bid(state, auction_id) do
    with {:ok, room} <- Auctions.fetch_room(auction_id),
         now = DateTime.utc_now(),
         {:bid, amount_cents} <- Demo.counter_bid(room, state.max_price_multiple, now),
         scope = random_bidder(state),
         {:ok, _bid} <- Auctions.place_bid(scope, auction_id, amount_cents) do
      :ok
    else
      _skipped_or_rejected -> :ok
    end
  end

  defp schedule_counter_bid(state, auction_id) do
    schedule_for_room(state, auction_id, Auctions.fetch_room(auction_id))
  end

  # The wait depends on the time left (Demo.counter_bid_delay/3): longer
  # near the end, so a demo user has a better chance to win.
  defp schedule_for_room(state, auction_id, {:ok, %{auction: auction}}) do
    delay_ms =
      state.delay_tiers
      |> Demo.counter_bid_delay(auction.ends_at, DateTime.utc_now())
      |> Enum.random()

    ref = make_ref()
    Process.send_after(self(), {:counter_bid, auction_id, ref}, delay_ms)
    %{state | pending: Map.put(state.pending, auction_id, ref)}
  end

  defp schedule_for_room(state, _auction_id, {:error, :not_found}), do: state

  defp random_bidder(state) do
    state.bidders
    |> Enum.random()
    |> Scope.for_user()
  end
end
