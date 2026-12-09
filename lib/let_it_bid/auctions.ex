defmodule LetItBid.Auctions do
  @moduledoc """
  The Auctions context: creating auctions, placing bids, and the reads the
  web layer needs.

  Each open auction has a `LetItBid.Auctions.Server` process that puts its
  bids in order. Postgres stays the source of truth: the server saves every
  change through the persistence functions here before replying, so a
  restarted server picks up exactly where the old one left off.
  """

  import Ecto.Query, warn: false

  alias Ecto.Changeset
  alias Phoenix.PubSub

  alias LetItBid.Accounts.{Scope, User}

  alias LetItBid.Auctions.{
    Auction,
    AuctionForm,
    Bid,
    BidForm,
    Condition,
    Event,
    Rules,
    Server,
    ServerSupervisor
  }

  alias LetItBid.{Clock, Repo}

  @pubsub LetItBid.PubSub
  @registry LetItBid.Auctions.Registry
  @all_auctions_topic "auctions"

  @type server_state :: %{
          id: integer(),
          status: Auction.status(),
          seller_id: integer(),
          starting_price_cents: pos_integer(),
          min_increment_cents: pos_integer(),
          ends_at: DateTime.t(),
          top_bid_id: integer() | nil,
          top_bid_cents: pos_integer() | nil
        }

  @type room :: %{
          auction: Auction.t(),
          bids: [Bid.t()],
          top_bid: Bid.t() | nil,
          minimum_cents: pos_integer()
        }

  @doc """
  Creates an auction sold by the scope's user and starts its server.
  """
  @spec create_auction(Scope.t(), map()) :: {:ok, Auction.t()} | {:error, Changeset.t()}
  def create_auction(%Scope{user: %User{} = seller}, attrs) do
    changeset =
      Auction.create_changeset(%Auction{seller_id: seller.id}, attrs, Clock.now())

    with {:ok, auction} <- Repo.insert(changeset) do
      {:ok, _pid} = ServerSupervisor.start_server(auction.id)
      :ok = broadcast(auction.id, {:auction_created, auction})
      {:ok, auction}
    end
  end

  @doc """
  The auction lengths a seller can pick on the "sell an item" form, as
  `{label, minutes}`.
  """
  @spec duration_options() :: [{String.t(), pos_integer()}]
  defdelegate duration_options(), to: AuctionForm

  @doc """
  The conditions a seller can pick, as `{label, value}`, best first.
  """
  @spec condition_options() :: [{String.t(), Condition.t()}]
  def condition_options, do: Condition.options()

  @doc """
  A changeset for the "sell an item" form, for live validation.
  """
  @spec change_auction_form(map()) :: Changeset.t()
  def change_auction_form(attrs \\ %{}), do: AuctionForm.changeset(%AuctionForm{}, attrs)

  @doc """
  Creates an auction from the "sell an item" form (prices in dollars, a
  duration). Returns the form changeset when the form is invalid.

  A valid form always makes a valid auction, so a failed insert here is a
  bug and raises.
  """
  @spec create_auction_from_form(Scope.t(), map()) ::
          {:ok, Auction.t()} | {:error, Changeset.t()}
  def create_auction_from_form(%Scope{} = scope, params) do
    with {:ok, form} <-
           params
           |> change_auction_form()
           |> Changeset.apply_action(:insert) do
      attrs = AuctionForm.to_auction_attrs(form, Clock.now())
      {:ok, _auction} = create_auction(scope, attrs)
    end
  end

  @doc """
  Places a bid for the scope's user. Returns `{:ok, bid}` once the bid is
  saved and broadcast, or why it was rejected.

  Starts the auction's server if it isn't running (e.g. after a deploy).
  If the server stops or disappears while the bid is on its way, the
  auction is checked in the database: closed returns `{:error, :closed}`,
  still open (the server crashed) sends the bid to the restarted server.
  """
  @spec place_bid(Scope.t(), integer(), integer()) ::
          {:ok, Bid.t()} | {:error, Rules.rejection() | :not_found}
  def place_bid(%Scope{user: %User{} = bidder}, auction_id, amount_cents) do
    bidder
    |> send_bid(auction_id, amount_cents)
    |> report_rejection(auction_id)
  end

  @doc """
  Places a bid from the bid form (an amount in dollars). Returns the form
  changeset when the amount is invalid, or why the auction rejected the bid.
  """
  @spec place_bid_from_form(Scope.t(), integer(), map()) ::
          {:ok, Bid.t()} | {:error, Changeset.t()} | {:error, Rules.rejection() | :not_found}
  def place_bid_from_form(%Scope{} = scope, auction_id, params) do
    with {:ok, form} <-
           params
           |> change_bid_form()
           |> Changeset.apply_action(:insert) do
      place_bid(scope, auction_id, BidForm.amount_cents(form))
    end
  end

  @doc """
  Kills an auction's running server, to show that it comes back: the
  supervisor restarts it, and it reloads its state from Postgres.
  """
  @spec crash_server(Scope.t(), integer()) :: {:ok, :crashed} | {:error, :not_running}
  def crash_server(%Scope{user: %User{}}, auction_id) do
    auction_id
    |> Server.whereis()
    |> kill_server()
  end

  @doc """
  The ids of the auctions whose server is running on this node, or `[]`
  before the auction Registry has started.
  """
  @spec running_auction_ids() :: [integer()]
  def running_auction_ids do
    @registry
    |> Process.whereis()
    |> registered_auction_ids()
  end

  @doc """
  Returns the running server for an open auction, starting it if needed.
  Doesn't start servers for closed or unknown auctions.
  """
  @spec ensure_server_started(integer()) :: {:ok, pid()} | {:error, :closed | :not_found}
  def ensure_server_started(auction_id) do
    case Server.whereis(auction_id) do
      pid when is_pid(pid) -> {:ok, pid}
      nil -> start_server_if_open(auction_id)
    end
  end

  @doc """
  Gets an auction. Raises `Ecto.NoResultsError` if it doesn't exist.
  """
  @spec get_auction!(integer()) :: Auction.t()
  def get_auction!(id), do: Repo.get!(Auction, id)

  @doc """
  Gets one auction, open or closed, with its seller loaded and
  `top_bid_cents` filled in (`nil` when nobody has bid).
  """
  @spec fetch_auction(integer()) :: {:ok, Auction.t()} | {:error, :not_found}
  def fetch_auction(id) do
    Auction
    |> where(id: ^id)
    |> with_top_bid_and_seller()
    |> Repo.one()
    |> found_or_not_found()
  end

  @doc """
  Lists open auctions, ending soonest first, with their sellers loaded and
  `top_bid_cents` filled in (`nil` when nobody has bid).
  """
  @spec list_open_auctions() :: [Auction.t()]
  def list_open_auctions do
    Auction
    |> where(status: :open)
    |> order_by(asc: :ends_at)
    |> with_top_bid_and_seller()
    |> Repo.all()
  end

  @doc """
  Lists an auction's bids, highest first, with their bidders loaded.
  """
  @spec bid_history(integer()) :: [Bid.t()]
  def bid_history(auction_id) do
    Bid
    |> where(auction_id: ^auction_id)
    |> order_by(desc: :amount_cents)
    |> preload(:bidder)
    |> Repo.all()
  end

  @doc """
  Everything an auction room shows: the auction (with its seller and
  `top_bid_cents`), its bids highest first with their bidders, the top bid,
  and the minimum next bid.
  """
  @spec fetch_room(integer()) :: {:ok, room()} | {:error, :not_found}
  def fetch_room(auction_id) do
    with {:ok, auction} <- fetch_auction(auction_id) do
      bids = bid_history(auction_id)

      room = %{
        auction: auction,
        bids: bids,
        top_bid: List.first(bids),
        minimum_cents: minimum_next_bid(auction)
      }

      {:ok, room}
    end
  end

  @doc """
  How a closed auction (a room from `fetch_room/1`) turned out for the
  scope's user: `:won` if theirs is the top bid, `:lost` if they bid but
  someone else won, otherwise `:none` (they never bid, they're logged out,
  or the auction is still open).
  """
  @spec bidder_outcome(room(), Scope.t() | nil) :: :won | :lost | :none
  def bidder_outcome(
        %{auction: %Auction{status: :closed}, top_bid: %Bid{bidder_id: user_id}},
        %Scope{user: %User{id: user_id}}
      ),
      do: :won

  def bidder_outcome(%{auction: %Auction{status: :closed}} = room, %Scope{user: user}) do
    if Enum.any?(room.bids, &(&1.bidder_id == user.id)), do: :lost, else: :none
  end

  def bidder_outcome(_room, _scope), do: :none

  @doc """
  A bid form prefilled with `minimum_cents`, shown in dollars.
  """
  @spec new_bid_form(pos_integer()) :: Changeset.t()
  def new_bid_form(minimum_cents),
    do: change_bid_form(%{"amount" => BidForm.dollars(minimum_cents)})

  @doc """
  The lowest amount the next bid on `auction` can be, from an auction with
  `top_bid_cents` filled in (see `fetch_auction/1`).
  """
  @spec minimum_next_bid(Auction.t()) :: pos_integer()
  defdelegate minimum_next_bid(auction), to: Rules

  @doc """
  The Presence topic for the people watching an auction's room.
  """
  @spec viewers_topic(integer()) :: String.t()
  def viewers_topic(auction_id), do: "auction_viewers:#{auction_id}"

  @doc """
  A changeset for the bid form, for live validation.
  """
  @spec change_bid_form(map()) :: Changeset.t()
  def change_bid_form(attrs \\ %{}), do: BidForm.changeset(%BidForm{}, attrs)

  @doc """
  The PubSub topic for an auction's events: `{:bid_placed, bid}`,
  `{:auction_extended, auction_id, ends_at}`, `{:auction_closed, auction}`
  and `{:server_started, auction_id}` (at creation, at boot, or after a crash).
  """
  @spec topic(integer()) :: String.t()
  def topic(auction_id), do: "auction:#{auction_id}"

  @doc """
  Subscribes the calling process to an auction's events (see `topic/1`).
  """
  @spec subscribe(integer()) :: :ok | {:error, term()}
  def subscribe(auction_id), do: PubSub.subscribe(@pubsub, topic(auction_id))

  @doc """
  Subscribes the calling process to every auction's events, plus
  `{:auction_created, auction}`. Used by pages that list auctions.
  """
  @spec subscribe_all() :: :ok | {:error, term()}
  def subscribe_all, do: PubSub.subscribe(@pubsub, @all_auctions_topic)

  @doc """
  Broadcasts an auction event to the auction's own topic and to the
  all-auctions topic (see `subscribe/1` and `subscribe_all/0`).
  """
  @spec broadcast(integer(), term()) :: :ok
  def broadcast(auction_id, message) do
    :ok = PubSub.broadcast(@pubsub, topic(auction_id), message)
    :ok = PubSub.broadcast(@pubsub, @all_auctions_topic, message)
  end

  @doc """
  Loads what an auction server needs to run: the auction's rules and the
  current top bid. Used by `LetItBid.Auctions.Server` on every (re)start.
  """
  @spec load_state(integer()) :: {:ok, server_state()} | {:error, :not_found}
  def load_state(auction_id) do
    case Repo.get(Auction, auction_id) do
      nil ->
        {:error, :not_found}

      auction ->
        top_bid = top_bid(auction_id)

        state = %{
          id: auction.id,
          status: auction.status,
          seller_id: auction.seller_id,
          starting_price_cents: auction.starting_price_cents,
          min_increment_cents: auction.min_increment_cents,
          ends_at: auction.ends_at,
          top_bid_id: top_bid && top_bid.id,
          top_bid_cents: top_bid && top_bid.amount_cents
        }

        {:ok, state}
    end
  end

  @doc """
  Saves a bid. Used by the auction server after `LetItBid.Auctions.Rules`
  has accepted it.
  """
  @spec insert_bid(integer(), integer(), integer()) :: {:ok, Bid.t()} | {:error, Changeset.t()}
  def insert_bid(auction_id, bidder_id, amount_cents) do
    with {:ok, bid} <- save_bid_and_event(auction_id, bidder_id, amount_cents) do
      :ok = report([:bid, :placed], %{amount_cents: amount_cents}, %{auction_id: auction_id})
      {:ok, bid}
    end
  end

  @doc """
  Saves a new end time after an anti-snipe extension. Used by the auction server.
  """
  @spec extend(integer(), DateTime.t()) :: :ok
  def extend(auction_id, ends_at) do
    {:ok, :extended} =
      Repo.transact(fn ->
        {1, _} =
          Auction
          |> where(id: ^auction_id)
          |> Repo.update_all(set: [ends_at: ends_at, updated_at: DateTime.utc_now()])

        :ok = save_event!(auction_id, :extended, %{ends_at: ends_at})
        {:ok, :extended}
      end)

    report([:extended], %{count: 1}, %{auction_id: auction_id})
  end

  @doc """
  Marks an auction closed, with its winning bid (or `nil` if nobody bid).
  Used by the auction server when its close timer fires.
  """
  @spec close(integer(), integer() | nil) :: {:ok, Auction.t()} | {:error, Changeset.t()}
  def close(auction_id, winning_bid_id) do
    with {:ok, auction} <- save_close_and_event(auction_id, winning_bid_id) do
      metadata = %{auction_id: auction_id, sold: not is_nil(winning_bid_id)}
      :ok = report([:closed], %{count: 1}, metadata)
      {:ok, auction}
    end
  end

  @doc """
  Records that an auction's server started (at creation, at boot, or after a
  crash). Used by the auction server once it has loaded an open auction.
  """
  @spec record_server_start(integer()) :: :ok
  def record_server_start(auction_id) do
    :ok = save_event!(auction_id, :server_started, %{})
    report([:server_started], %{count: 1}, %{auction_id: auction_id})
  end

  @doc """
  Lists an auction's events, oldest first.
  """
  @spec list_events(integer()) :: [Event.t()]
  def list_events(auction_id) do
    Event
    |> where(auction_id: ^auction_id)
    |> order_by(asc: :inserted_at, asc: :id)
    |> Repo.all()
  end

  defp kill_server(nil), do: {:error, :not_running}

  defp kill_server(pid) do
    Process.exit(pid, :kill)
    {:ok, :crashed}
  end

  defp found_or_not_found(nil), do: {:error, :not_found}
  defp found_or_not_found(record), do: {:ok, record}

  # Each write and its audit row (an Event, not telemetry) commit together.
  # Callers report telemetry only after this returns, so the dashboard never
  # counts a write that rolled back.
  defp save_bid_and_event(auction_id, bidder_id, amount_cents) do
    Repo.transact(fn ->
      with {:ok, bid} <- save_bid(auction_id, bidder_id, amount_cents) do
        data = %{bid_id: bid.id, bidder_id: bidder_id, amount_cents: amount_cents}
        :ok = save_event!(auction_id, :bid_placed, data)
        {:ok, bid}
      end
    end)
  end

  defp save_close_and_event(auction_id, winning_bid_id) do
    Repo.transact(fn ->
      with {:ok, auction} <- save_close(auction_id, winning_bid_id) do
        :ok = save_event!(auction_id, :closed, %{winning_bid_id: winning_bid_id})
        {:ok, auction}
      end
    end)
  end

  defp save_bid(auction_id, bidder_id, amount_cents) do
    %Bid{auction_id: auction_id, bidder_id: bidder_id}
    |> Bid.changeset(%{amount_cents: amount_cents})
    |> Repo.insert()
  end

  defp save_close(auction_id, winning_bid_id) do
    Auction
    |> Repo.get!(auction_id)
    |> Changeset.change(status: :closed, winning_bid_id: winning_bid_id)
    |> Repo.update()
  end

  # Events are written by the code, never from user input, so a failure here
  # is a bug and raises (rolling back the change it records).
  defp save_event!(auction_id, type, data) do
    %Event{auction_id: auction_id}
    |> Event.changeset(%{type: type, data: data})
    |> Repo.insert!()

    :ok
  end

  defp send_bid(bidder, auction_id, amount_cents) do
    with {:ok, pid} <- ensure_server_started(auction_id) do
      Server.place_bid(pid, bidder.id, amount_cents)
    end
  catch
    :exit, {reason, {GenServer, :call, _}} when reason in [:normal, :noproc] ->
      bid_after_lost_server(bidder, auction_id, amount_cents)
  end

  defp report_rejection({:error, reason} = rejected, auction_id) do
    :ok = report([:bid, :rejected], %{count: 1}, %{auction_id: auction_id, reason: reason})
    rejected
  end

  defp report_rejection(placed, _auction_id), do: placed

  # The telemetry poller asks before the Registry has started.
  defp registered_auction_ids(nil), do: []

  defp registered_auction_ids(_registry),
    do: Registry.select(@registry, [{{:"$1", :_, :_}, [], [:"$1"]}])

  # Telemetry for LiveDashboard (LetItBidWeb.Telemetry), under [:let_it_bid, :auctions].
  defp report(event, measurements, metadata),
    do: :telemetry.execute([:let_it_bid, :auctions | event], measurements, metadata)

  # Skips the Registry, which can still point at the dead server, and asks
  # the supervisor, which has already handled the crash.
  defp bid_after_lost_server(bidder, auction_id, amount_cents) do
    with {:ok, pid} <- start_server_if_open(auction_id) do
      Server.place_bid(pid, bidder.id, amount_cents)
    end
  end

  defp start_server_if_open(auction_id) do
    case Repo.get(Auction, auction_id) do
      nil -> {:error, :not_found}
      %Auction{status: :closed} -> {:error, :closed}
      %Auction{status: :open} -> ServerSupervisor.start_server(auction_id)
    end
  end

  defp with_top_bid_and_seller(query) do
    top_bids =
      from b in Bid,
        group_by: b.auction_id,
        select: %{auction_id: b.auction_id, amount_cents: max(b.amount_cents)}

    from a in query,
      left_join: t in subquery(top_bids),
      on: t.auction_id == a.id,
      preload: [:seller],
      select_merge: %{top_bid_cents: t.amount_cents}
  end

  defp top_bid(auction_id) do
    Bid
    |> where(auction_id: ^auction_id)
    |> order_by(desc: :amount_cents)
    |> limit(1)
    |> Repo.one()
  end
end
