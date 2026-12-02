defmodule LetItBid.Reports do
  @moduledoc """
  Reporting over closed auctions, read from the SQL views in the `reporting`
  schema. The views are the one definition of each metric: this context and
  the Metabase dashboard both read them.
  """

  import Ecto.Query

  alias LetItBid.Repo
  alias LetItBid.Reports.{AuctionReport, BidderReport, DailyServerStarts, WeeklySales}

  @kinds ~w[house house_bot demo real]a

  @typedoc """
  Who a user is in reports: the house (the house seller and its archive),
  one of the house bots, a demo user, or a real user.
  """
  @type kind :: :house | :house_bot | :demo | :real

  @type headline :: %{
          closed: non_neg_integer(),
          sold: non_neg_integer(),
          sell_through: Decimal.t() | nil,
          gmv_cents: non_neg_integer(),
          avg_bids_per_auction: Decimal.t() | nil,
          restarts_last_7_days: non_neg_integer()
        }

  @doc """
  The kinds of user reports tell apart.
  """
  @spec kinds() :: [kind()]
  def kinds, do: @kinds

  @doc """
  Every closed auction, the most recently closed first.
  """
  @spec auctions() :: [AuctionReport.t()]
  def auctions do
    AuctionReport
    |> order_by(desc: :closed_at, desc: :id)
    |> Repo.all()
  end

  @doc """
  Sales by week, the oldest week first.
  """
  @spec weekly_sales() :: [WeeklySales.t()]
  def weekly_sales do
    WeeklySales
    |> order_by(:week)
    |> Repo.all()
  end

  @doc """
  Everyone who bid on a closed auction, the most wins first, then the most
  won.
  """
  @spec bidders() :: [BidderReport.t()]
  def bidders do
    BidderReport
    |> by_wins()
    |> Repo.all()
  end

  @doc """
  The last `count` weeks of sales, the oldest of them first.
  """
  @spec recent_weeks(pos_integer()) :: [WeeklySales.t()]
  def recent_weeks(count) do
    WeeklySales
    |> order_by(desc: :week)
    |> limit(^count)
    |> Repo.all()
    |> Enum.reverse()
  end

  @doc """
  The `count` bidders with the most wins (then the most won), in the order
  of `bidders/0`.
  """
  @spec top_bidders(pos_integer()) :: [BidderReport.t()]
  def top_bidders(count) do
    BidderReport
    |> by_wins()
    |> limit(^count)
    |> Repo.all()
  end

  @doc """
  Auction server starts and restarts by day, the oldest day first.
  """
  @spec server_starts_daily() :: [DailyServerStarts.t()]
  def server_starts_daily do
    DailyServerStarts
    |> order_by(:day)
    |> Repo.all()
  end

  @doc """
  The headline numbers: closed and sold auctions, sell-through, GMV, average
  bids per closed auction, and server restarts in the 7 days up to `today`
  (`today` and the 6 days before it). Rates are `nil` when nothing has closed.
  """
  @spec headline(Date.t()) :: headline()
  def headline(today \\ Date.utc_today()) do
    totals =
      AuctionReport
      |> select([a], %{
        closed: count(),
        sold: filter(count(), a.sold),
        gmv_cents: type(coalesce(sum(a.final_price_cents), 0), :integer),
        bids: type(coalesce(sum(a.bid_count), 0), :integer)
      })
      |> Repo.one()

    week_start = Date.add(today, -6)

    %{
      closed: totals.closed,
      sold: totals.sold,
      sell_through: ratio(totals.sold, totals.closed, 4),
      gmv_cents: totals.gmv_cents,
      avg_bids_per_auction: ratio(totals.bids, totals.closed, 2),
      restarts_last_7_days: restarts_between(week_start, today)
    }
  end

  defp by_wins(query), do: order_by(query, desc: :wins, desc: :amount_won_cents, asc: :name)

  defp restarts_between(first_day, last_day) do
    DailyServerStarts
    |> where([d], d.day >= ^first_day and d.day <= ^last_day)
    |> select([d], type(coalesce(sum(d.restarts), 0), :integer))
    |> Repo.one()
  end

  defp ratio(_count, 0, _places), do: nil

  defp ratio(count, total, places) do
    count
    |> Decimal.new()
    |> Decimal.div(total)
    |> Decimal.round(places)
  end
end
