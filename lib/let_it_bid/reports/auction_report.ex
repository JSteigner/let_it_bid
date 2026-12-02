defmodule LetItBid.Reports.AuctionReport do
  @moduledoc """
  One closed auction, as the `reporting.auctions` view reports it: its final
  price, whether it sold, and counts of its bids, extensions and server
  starts. Read-only.
  """

  use Ecto.Schema

  alias LetItBid.Auctions.Auction
  alias LetItBid.Reports

  @conditions Enum.map(Auction.condition_options(), &elem(&1, 1))
  @kinds Reports.kinds()

  @type t :: %__MODULE__{
          id: integer(),
          title: String.t(),
          condition: Auction.condition() | nil,
          seller_id: integer(),
          seller_name: String.t(),
          seller_kind: Reports.kind(),
          closed_at: DateTime.t(),
          week: Date.t(),
          starting_price_cents: pos_integer(),
          final_price_cents: pos_integer() | nil,
          sold: boolean(),
          bid_count: non_neg_integer(),
          bidder_count: non_neg_integer(),
          last_minute_bid_count: non_neg_integer(),
          extension_count: non_neg_integer(),
          server_starts: non_neg_integer(),
          restarts: non_neg_integer()
        }

  @primary_key false
  @schema_prefix "reporting"

  schema "auctions" do
    field :id, :integer
    field :title, :string
    field :condition, Ecto.Enum, values: @conditions
    field :seller_id, :integer
    field :seller_name, :string
    field :seller_kind, Ecto.Enum, values: @kinds
    field :closed_at, :utc_datetime_usec
    field :week, :date
    field :starting_price_cents, :integer
    field :final_price_cents, :integer
    field :sold, :boolean
    field :bid_count, :integer
    field :bidder_count, :integer
    field :last_minute_bid_count, :integer
    field :extension_count, :integer
    field :server_starts, :integer
    field :restarts, :integer
  end
end
