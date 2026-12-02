defmodule LetItBid.Reports.BidderReport do
  @moduledoc """
  One bidder's record on closed auctions, as the `reporting.bidders` view
  reports it: bids, auctions bid on, wins, win rate and the amount won.
  Bidders are shown by display name, never by email. Read-only.
  """

  use Ecto.Schema

  alias LetItBid.Reports

  @kinds Reports.kinds()

  @type t :: %__MODULE__{
          bidder_id: integer(),
          name: String.t(),
          kind: Reports.kind(),
          bids: pos_integer(),
          auctions_bid_on: pos_integer(),
          wins: non_neg_integer(),
          win_rate: Decimal.t(),
          amount_won_cents: non_neg_integer()
        }

  @primary_key false
  @schema_prefix "reporting"

  schema "bidders" do
    field :bidder_id, :integer
    field :name, :string
    field :kind, Ecto.Enum, values: @kinds
    field :bids, :integer
    field :auctions_bid_on, :integer
    field :wins, :integer
    field :win_rate, :decimal
    field :amount_won_cents, :integer
  end
end
