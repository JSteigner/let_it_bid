defmodule LetItBid.Reports.History do
  @moduledoc """
  Seeds a past of closed auctions, so reports have history to show: the demo
  keeper deletes closed house auctions after a day.

  The auctions are sold by an archive account (`archive@letitbid.invalid`)
  that demo cleanup never touches. Their bids come from seeded collectors,
  the house bots and the "former demo user" placeholder, and every change
  has its event, as if the app had recorded it: server starts (and the odd
  restart), bids, anti-snipe extensions decided by
  `LetItBid.Auctions.Rules.maybe_extend/4`, and the close.

  Backdated rows can't go through `LetItBid.Auctions`, which only takes
  bids on running auctions, so they're inserted directly, in one
  transaction.
  """

  import Ecto.Query

  alias LetItBid.Accounts.User
  alias LetItBid.Auctions.{Auction, Bid, Event, Rules}
  alias LetItBid.{Demo, Repo}

  @archive_email "archive@letitbid.invalid"

  @collector_names ~w[
    toy.hunter figure.fan blind.box.betty retro.robin plush.pal vinyl.vic
    chase.charlie mint.maya loose.lou boxed.bea shelf.sam grail.gary
  ]

  # Bids per auction, picked at random; the zeros leave about one auction in
  # six unsold.
  @bid_counts [0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12]

  @snipe_chance 0.25
  @restart_chance 0.05
  @demo_bid_chance 0.15
  @bot_bid_chance 0.3

  @type counts :: %{auctions: non_neg_integer(), bids: non_neg_integer()}

  @doc """
  Seeds `days` days of closed auctions ending before `now`, unless the
  archive already has some.

  Options:
    * `:days` - how many days back (default 90)
    * `:per_day` - a range for the number of auctions each day (default `2..6`)
    * `:seed` - the random seed, so a run can be repeated (default 2026)
    * `:now` - the end of the history (default: the current time)
  """
  @spec seed(keyword()) :: {:ok, counts()} | {:error, :already_seeded}
  def seed(opts \\ []) do
    days = Keyword.get(opts, :days, 90)
    per_day = Keyword.get(opts, :per_day, 2..6)
    now = Keyword.get(opts, :now, DateTime.utc_now())
    _state = :rand.seed(:exsss, Keyword.get(opts, :seed, 2026))

    Repo.transact(fn ->
      archive = get_or_create_user!(@archive_email)
      seed_unless_archived(archive, days, per_day, now)
    end)
  end

  defp seed_unless_archived(archive, days, per_day, now) do
    archived? =
      Auction
      |> where(seller_id: ^archive.id)
      |> Repo.exists?()

    if archived?,
      do: {:error, :already_seeded},
      else: {:ok, seed_days(archive, days, per_day, now)}
  end

  # Each day back from `now` gets `per_day` auctions, ending at a random time
  # that day (at least 10 minutes before `now`).
  defp seed_days(archive, days, per_day, now) do
    bidders = bidders()
    anti_snipe = anti_snipe_config()

    planned_ends =
      for day <- 0..(days - 1)//1, _auction <- 1..Enum.random(per_day)//1 do
        DateTime.add(now, -(day * 86_400 + Enum.random(600..86_399)), :second)
      end

    planned_ends
    |> Enum.map(&seed_auction!(archive, bidders, anti_snipe, &1))
    |> Enum.reduce(%{auctions: 0, bids: 0}, fn bids, counts ->
      %{auctions: counts.auctions + 1, bids: counts.bids + bids}
    end)
  end

  # Inserts one closed auction with its bids and events; returns its number
  # of bids.
  defp seed_auction!(archive, bidders, anti_snipe, planned_end) do
    item = Enum.random(Demo.catalog())
    started_at = DateTime.add(planned_end, -Enum.random(30..180) * 60, :second)
    {bid_times, extensions, ends_at} = timeline(started_at, planned_end, anti_snipe)

    auction =
      Repo.insert!(%Auction{
        title: item.title,
        description: item.description,
        condition: String.to_existing_atom(item.condition),
        starting_price_cents: item.starting_price_cents,
        min_increment_cents: item.min_increment_cents,
        seller_id: archive.id,
        status: :closed,
        ends_at: ends_at,
        inserted_at: started_at,
        updated_at: ends_at
      })

    {_count, bids} =
      auction
      |> bid_rows(bid_times, bidders)
      |> then(&Repo.insert_all(Bid, &1, returning: true))

    winning_bid_id = winning_bid_id(bids)

    {1, _} =
      Auction
      |> where(id: ^auction.id)
      |> Repo.update_all(set: [winning_bid_id: winning_bid_id])

    {_count, _} =
      auction
      |> event_rows(bids, extensions, winning_bid_id)
      |> then(&Repo.insert_all(Event, &1))

    length(bids)
  end

  # Bid times, the extensions they caused and the final end. Ordinary bids
  # land before the anti-snipe window, more of them near the end; in about
  # one auction in four, 1 to 3 last bids snipe inside the window, and the
  # rules decide each extension as the app would.
  defp timeline(started_at, planned_end, {window_ms, _extension_ms} = anti_snipe) do
    bid_count = Enum.random(@bid_counts)
    snipes = snipe_count(bid_count)

    planned = {[], [], planned_end}

    after_bids =
      started_at
      |> early_bid_times(planned_end, bid_count - snipes, window_ms)
      |> Enum.reduce(planned, &place(&1, &2, anti_snipe))

    {times, extensions, ends_at} =
      Enum.reduce(1..snipes//1, after_bids, fn _snipe, {_times, _extensions, ends_at} = acc ->
        ends_at
        |> DateTime.add(-Enum.random(1..(window_ms - 1)), :millisecond)
        |> place(acc, anti_snipe)
      end)

    {Enum.reverse(times), Enum.reverse(extensions), ends_at}
  end

  defp snipe_count(0), do: 0

  defp snipe_count(bid_count) do
    if :rand.uniform() < @snipe_chance,
      do: min(bid_count, Enum.random(1..3)),
      else: 0
  end

  defp early_bid_times(_started_at, _planned_end, 0, _window_ms), do: []

  defp early_bid_times(started_at, planned_end, count, window_ms) do
    span_ms = DateTime.diff(planned_end, started_at, :millisecond) - window_ms - 2_000

    offsets =
      for _bid <- 1..count, do: 1_000 + trunc(span_ms * :rand.uniform() ** 0.4)

    offsets
    |> Enum.sort()
    |> Enum.scan(&max(&1, &2 + 1))
    |> Enum.map(&DateTime.add(started_at, &1, :millisecond))
  end

  defp place(at, {times, extensions, ends_at}, {window_ms, extension_ms}) do
    case Rules.maybe_extend(ends_at, at, window_ms, extension_ms) do
      {:extended, new_ends_at} -> {[at | times], [{at, new_ends_at} | extensions], new_ends_at}
      :unchanged -> {[at | times], extensions, ends_at}
    end
  end

  # Climbing amounts from the starting price, never the same bidder twice in
  # a row.
  defp bid_rows(auction, times, bidders) do
    {rows, _last} =
      Enum.map_reduce(times, {nil, nil}, fn at, {last_amount, last_bidder_id} ->
        amount_cents = next_amount(last_amount, auction)
        bidder = pick_bidder(bidders, last_bidder_id)

        row = %{
          auction_id: auction.id,
          bidder_id: bidder.id,
          amount_cents: amount_cents,
          inserted_at: at
        }

        {row, {amount_cents, bidder.id}}
      end)

    rows
  end

  defp next_amount(nil, auction), do: auction.starting_price_cents
  defp next_amount(last, auction), do: last + auction.min_increment_cents * Enum.random(1..3)

  defp pick_bidder(bidders, last_bidder_id) do
    bidder = random_bidder(bidders)
    if bidder.id == last_bidder_id, do: pick_bidder(bidders, last_bidder_id), else: bidder
  end

  defp random_bidder(%{demo: demo, bots: bots, collectors: collectors}) do
    roll = :rand.uniform()

    cond do
      roll < @demo_bid_chance -> demo
      roll < @demo_bid_chance + @bot_bid_chance -> Enum.random(bots)
      true -> Enum.random(collectors)
    end
  end

  defp winning_bid_id([]), do: nil

  defp winning_bid_id(bids) do
    bids
    |> Enum.max_by(& &1.amount_cents)
    |> Map.fetch!(:id)
  end

  # The server start, any restart, each bid and extension, then the close.
  defp event_rows(auction, bids, extensions, winning_bid_id) do
    started = event(auction, :server_started, auction.inserted_at, %{})

    placed =
      for bid <- bids do
        data = %{bid_id: bid.id, bidder_id: bid.bidder_id, amount_cents: bid.amount_cents}
        event(auction, :bid_placed, bid.inserted_at, data)
      end

    extended =
      for {at, ends_at} <- extensions, do: event(auction, :extended, at, %{ends_at: ends_at})

    closed = event(auction, :closed, auction.ends_at, %{winning_bid_id: winning_bid_id})

    [started] ++ placed ++ extended ++ restarts(auction) ++ [closed]
  end

  defp restarts(auction) do
    if :rand.uniform() < @restart_chance do
      duration_ms = DateTime.diff(auction.ends_at, auction.inserted_at, :millisecond)
      at = DateTime.add(auction.inserted_at, Enum.random(1..(duration_ms - 1)), :millisecond)
      [event(auction, :server_started, at, %{})]
    else
      []
    end
  end

  defp event(auction, type, at, data),
    do: %{auction_id: auction.id, type: type, data: data, inserted_at: at}

  defp bidders do
    collectors = Enum.map(@collector_names, &get_or_create_user!("#{&1}@letitbid.invalid"))
    %{collectors: collectors, bots: Demo.house_bidders!(), demo: Demo.former_demo_user!()}
  end

  defp anti_snipe_config do
    config = Application.fetch_env!(:let_it_bid, LetItBid.Auctions)

    {Keyword.fetch!(config, :anti_snipe_window_ms),
     Keyword.fetch!(config, :anti_snipe_extension_ms)}
  end

  defp get_or_create_user!(email) do
    Repo.get_by(User, email: email) || insert_confirmed_user!(email)
  end

  defp insert_confirmed_user!(email) do
    %User{demo: false, confirmed_at: DateTime.utc_now(:second)}
    |> User.email_changeset(%{email: email})
    |> Repo.insert!()
  end
end
