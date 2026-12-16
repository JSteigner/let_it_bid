defmodule LetItBid.Auctions.Rehydrator do
  @moduledoc """
  Runs once at boot and starts a server for every open auction, so a deploy
  or a node restart doesn't leave auctions without one. Each server reloads
  its state from Postgres; an auction that ended while the node was down
  closes right away.

  Turned off in tests with `config :let_it_bid, start_rehydrator: false`.
  """

  use Task, restart: :transient

  alias LetItBid.Auctions
  alias LetItBid.Repo

  @doc """
  Starts the task as part of the supervision tree, or returns `:ignore`
  when `start_rehydrator` is off.
  """
  @spec start_link(term()) :: {:ok, pid()} | :ignore
  def start_link(_arg) do
    if Application.get_env(:let_it_bid, :start_rehydrator, true) do
      Task.start_link(&run/0)
    else
      :ignore
    end
  end

  @doc """
  Waits for the database (`LetItBid.Repo.wait_until_ready/1`, with
  `wait_opts`), then starts a server for every open auction.
  """
  @spec run([Repo.wait_option()]) :: :ok
  def run(wait_opts \\ []) do
    :ok = Repo.wait_until_ready(wait_opts)

    for auction <- Auctions.list_open_auctions() do
      :ok = start_server(auction.id)
    end

    :ok
  end

  # Boot doesn't wait for run/0, so an auction can close (a bid starts its
  # server, which closes an overdue auction) or be deleted (demo cleanup)
  # after the list is read. Either way it needs no server. Any other error
  # still crashes.
  defp start_server(auction_id) do
    case Auctions.ensure_server_started(auction_id) do
      {:ok, _pid} -> :ok
      {:error, reason} when reason in [:closed, :not_found] -> :ok
    end
  end
end
