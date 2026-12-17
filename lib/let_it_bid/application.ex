defmodule LetItBid.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      LetItBidWeb.Telemetry,
      LetItBid.Repo,
      # A boot step, not a process: holds up the rest of the tree until the
      # database answers (Fly pauses an idle one, and it takes seconds to
      # wake). Blocking boot is the point here, so the Endpoint opens its port
      # only once queries work. Raises, stopping the boot, if it never does.
      %{id: :wait_for_database, start: {LetItBid.Repo, :wait_at_boot, [[]]}},
      {DNSCluster, query: Application.get_env(:let_it_bid, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: LetItBid.PubSub},
      # Viewer counts in auction rooms; needs PubSub, and must run before the
      # Endpoint because rooms track viewers as they mount.
      LetItBidWeb.Presence,
      # Auction servers need Repo and PubSub; the Endpoint needs them running
      # before it takes requests.
      {Registry, keys: :unique, name: LetItBid.Auctions.Registry},
      LetItBid.Auctions.ServerSupervisor,
      # Needs the Registry and ServerSupervisor. Boot doesn't wait for it to
      # finish, so requests can arrive while it runs; rooms and bids start any
      # server it hasn't reached yet.
      LetItBid.Auctions.Rehydrator,
      # Creates house auctions (needs ServerSupervisor, Repo and PubSub) and
      # counts open ones from Postgres, so it doesn't wait for the Rehydrator.
      # Runs before the Endpoint so the house listings exist before requests.
      LetItBid.Demo.Keeper,
      # Counter-bids demo users on house auctions (needs PubSub, Repo and the
      # auction servers). Order relative to the Keeper doesn't matter.
      LetItBid.Demo.Bidders,
      # Start to serve requests, typically the last entry
      LetItBidWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: LetItBid.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    LetItBidWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
