defmodule LetItBidWeb.Telemetry do
  @moduledoc """
  Supervises telemetry pollers and defines the metrics shown in LiveDashboard.
  """

  use Supervisor

  import Telemetry.Metrics

  alias LetItBid.Auctions
  alias LetItBidWeb.Presence

  @doc "Starts the telemetry supervisor."
  @spec start_link(term()) :: Supervisor.on_start()
  def start_link(arg) do
    Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
  end

  @impl true
  def init(_arg) do
    children = [
      # Before the poller, so its first measurements are recorded.
      {LetItBidWeb.MetricsHistory, metrics: metrics()},
      # Telemetry poller will execute the given period measurements
      # every 10_000ms. Learn more here: https://telemetry-metrics.hexdocs.pm
      {:telemetry_poller, measurements: periodic_measurements(), period: 10_000}
      # Add reporters as children of your supervision tree.
      # {Telemetry.Metrics.ConsoleReporter, metrics: metrics()}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  @doc "Metrics reported to LiveDashboard."
  @spec metrics() :: [Telemetry.Metrics.t()]
  def metrics do
    [
      # Phoenix Metrics
      summary("phoenix.endpoint.start.system_time",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.endpoint.stop.duration",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.start.system_time",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.exception.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.stop.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.socket_connected.duration",
        unit: {:native, :millisecond}
      ),
      sum("phoenix.socket_drain.count"),
      summary("phoenix.channel_joined.duration",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.channel_handled_in.duration",
        tags: [:event],
        unit: {:native, :millisecond}
      ),

      # Database Metrics
      summary("let_it_bid.repo.query.total_time",
        unit: {:native, :millisecond},
        description: "The sum of the other measurements"
      ),
      summary("let_it_bid.repo.query.decode_time",
        unit: {:native, :millisecond},
        description: "The time spent decoding the data received from the database"
      ),
      summary("let_it_bid.repo.query.query_time",
        unit: {:native, :millisecond},
        description: "The time spent executing the query"
      ),
      summary("let_it_bid.repo.query.queue_time",
        unit: {:native, :millisecond},
        description: "The time spent waiting for a database connection"
      ),
      summary("let_it_bid.repo.query.idle_time",
        unit: {:native, :millisecond},
        description:
          "The time the connection spent waiting before being checked out for the query"
      ),

      # Auction Metrics (events from LetItBid.Auctions, and measure_auctions/0)
      counter("let_it_bid.auctions.bid.placed.count", description: "Bids placed"),
      summary("let_it_bid.auctions.bid.placed.amount_cents",
        description: "Bid amounts, in cents"
      ),
      counter("let_it_bid.auctions.bid.rejected.count",
        tags: [:reason],
        description: "Bids turned down, by reason"
      ),
      counter("let_it_bid.auctions.extended.count", description: "Anti-snipe extensions"),
      counter("let_it_bid.auctions.closed.count",
        tags: [:sold],
        description: "Auctions closed, sold or not"
      ),
      counter("let_it_bid.auctions.server_started.count",
        description: "Auction servers started: at creation, at boot and after a crash"
      ),
      last_value("let_it_bid.auctions.running.servers", description: "Running auction servers"),
      last_value("let_it_bid.auctions.running.viewers",
        description: "People watching auction rooms"
      ),

      # VM Metrics
      summary("vm.memory.total", unit: {:byte, :kilobyte}),
      summary("vm.total_run_queue_lengths.total"),
      summary("vm.total_run_queue_lengths.cpu"),
      summary("vm.total_run_queue_lengths.io")
    ]
  end

  @doc """
  Emits `[:let_it_bid, :auctions, :running]` with how many auction servers
  are running and how many people are watching them. Reads only memory, so
  polling it never wakes the database.
  """
  @spec measure_auctions() :: :ok
  def measure_auctions do
    ids = Auctions.running_auction_ids()
    viewers = Enum.sum_by(ids, &Presence.viewer_count/1)

    :telemetry.execute([:let_it_bid, :auctions, :running], %{
      servers: length(ids),
      viewers: viewers
    })
  end

  defp periodic_measurements do
    [{__MODULE__, :measure_auctions, []}]
  end
end
