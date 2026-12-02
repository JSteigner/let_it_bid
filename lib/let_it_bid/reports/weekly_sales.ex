defmodule LetItBid.Reports.WeeklySales do
  @moduledoc """
  One week of closed auctions (UTC, starting Monday), as the
  `reporting.weekly_sales` view reports it: how many closed and sold, the
  sell-through rate, GMV (the winning bids added up) and the median price
  lift (final price ÷ starting price, for sold auctions). Read-only.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{
          week: Date.t(),
          closed: pos_integer(),
          sold: non_neg_integer(),
          sell_through: Decimal.t(),
          gmv_cents: non_neg_integer(),
          median_price_lift: Decimal.t() | nil
        }

  @primary_key false
  @schema_prefix "reporting"

  schema "weekly_sales" do
    field :week, :date
    field :closed, :integer
    field :sold, :integer
    field :sell_through, :decimal
    field :gmv_cents, :integer
    field :median_price_lift, :decimal
  end
end
