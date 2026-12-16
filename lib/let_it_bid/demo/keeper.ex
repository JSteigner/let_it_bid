defmodule LetItBid.Demo.Keeper do
  @moduledoc """
  Keeps the demo running: fills the house listings at boot, relists when a
  house auction closes, and cleans up expired demo data when it starts and
  every hour after (see `LetItBid.Demo`). The cleanup at start matters on a
  host that stops idle machines, where the app may never stay up an hour.

  The application doesn't start it in the test environment
  (`config :let_it_bid, start_demo_keeper: false` in `config/test.exs`), so
  it can't create or delete data during unrelated tests. Its own tests start
  it themselves by passing `enabled: true` to `start_link/1`.
  """

  use GenServer

  require Logger

  alias LetItBid.Auctions
  alias LetItBid.Auctions.Auction
  alias LetItBid.Demo
  alias LetItBid.Repo

  # Auction events on the all-auctions topic that need nothing from the
  # keeper. A house auction closing is handled by its own clause first.
  @ignored_events ~w[auction_closed auction_created bid_placed auction_extended server_started]a

  @doc """
  Starts the keeper, or returns `:ignore` when it's turned off.

  Options (each defaults to `config :let_it_bid, LetItBid.Demo`):
  `:enabled`, `:listings`, `:cleanup_interval_ms`, `:max_age_ms`. Also
  `:database`, the options for `LetItBid.Repo.wait_until_ready/1`, which it
  calls before its first query (default `[]`).
  """
  @spec start_link(keyword()) :: GenServer.on_start() | :ignore
  def start_link(opts) do
    if Keyword.get(opts, :enabled, Application.get_env(:let_it_bid, :start_demo_keeper, true)) do
      GenServer.start_link(__MODULE__, opts, name: __MODULE__)
    else
      :ignore
    end
  end

  @impl true
  def init(opts) do
    config = Application.fetch_env!(:let_it_bid, Demo)

    state = %{
      listings: Keyword.get(opts, :listings, config[:listings]),
      cleanup_interval_ms: Keyword.get(opts, :cleanup_interval_ms, config[:cleanup_interval_ms]),
      max_age_ms: Keyword.get(opts, :max_age_ms, config[:max_age_ms]),
      database: Keyword.get(opts, :database, []),
      house_id: nil,
      cleanup_ref: nil
    }

    {:ok, state, {:continue, :start}}
  end

  @impl true
  def handle_continue(:start, state) do
    :ok = Repo.wait_until_ready(state.database)
    :ok = Auctions.subscribe_all()
    state = %{state | house_id: Demo.house_seller!().id}
    {:ok, _created} = Demo.ensure_listings(state.listings)
    :ok = clean_up(state)

    {:noreply, schedule_cleanup(state)}
  end

  @impl true
  def handle_info({:auction_closed, %Auction{seller_id: house_id}}, %{house_id: house_id} = state) do
    {:ok, _created} = Demo.ensure_listings(state.listings)
    {:noreply, state}
  end

  def handle_info({:cleanup, ref}, %{cleanup_ref: ref} = state) do
    :ok = clean_up(state)
    {:noreply, schedule_cleanup(state)}
  end

  # Only one cleanup timer is ever pending, so a stale ref shouldn't arrive;
  # if one does, it's ignored, as every timer message with an old ref is.
  def handle_info({:cleanup, _stale_ref}, state), do: {:noreply, state}

  def handle_info(event, state) when elem(event, 0) in @ignored_events,
    do: {:noreply, state}

  defp clean_up(state) do
    cutoff = DateTime.add(DateTime.utc_now(), -state.max_age_ms, :millisecond)
    {:ok, deleted} = Demo.delete_expired(cutoff)

    Logger.info(
      "Demo cleanup deleted #{deleted.auctions} auction(s) and #{deleted.users} user(s)"
    )
  end

  defp schedule_cleanup(state) do
    ref = make_ref()
    Process.send_after(self(), {:cleanup, ref}, state.cleanup_interval_ms)
    %{state | cleanup_ref: ref}
  end
end
