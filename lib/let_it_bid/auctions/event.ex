defmodule LetItBid.Auctions.Event do
  @moduledoc """
  Something that happened to an auction: a bid, an anti-snipe extension, the
  close, or its server (re)starting. Append-only, written in the same
  transaction as the change it records, for reporting.

  `data` is stored as JSON, so its keys read back as strings.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias LetItBid.Auctions.Auction

  @required_fields ~w[type]a
  @optional_fields ~w[data]a
  @fields @required_fields ++ @optional_fields

  @types ~w[bid_placed extended closed server_started]a

  @type type :: :bid_placed | :extended | :closed | :server_started

  @type t :: %__MODULE__{
          id: integer() | nil,
          type: type() | nil,
          data: map(),
          auction_id: integer() | nil,
          auction: Auction.t() | Ecto.Association.NotLoaded.t() | nil,
          inserted_at: DateTime.t() | nil
        }

  schema "auction_events" do
    field :type, Ecto.Enum, values: @types
    field :data, :map, default: %{}

    belongs_to :auction, Auction

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @doc "Changeset for a new event. `auction_id` is set by the code, not cast."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(event, attrs) do
    event
    |> cast(attrs, @fields)
    |> validate_required(@required_fields)
    |> assoc_constraint(:auction)
  end
end
