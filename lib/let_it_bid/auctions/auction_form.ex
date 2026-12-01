defmodule LetItBid.Auctions.AuctionForm do
  @moduledoc """
  The "sell an item" form, as a seller fills it in: prices in dollars and a
  duration. `to_auction_attrs/2` turns a valid form into the attributes
  `LetItBid.Auctions.create_auction/2` takes (integer cents and an `ends_at`).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias LetItBid.Auctions.Auction

  @required_fields ~w[title starting_price min_increment duration_minutes condition]a
  @optional_fields ~w[description]a
  @fields @required_fields ++ @optional_fields

  @duration_options [{"5 minutes", 5}, {"15 minutes", 15}, {"1 hour", 60}, {"1 day", 1_440}]
  @max_price 1_000_000
  @conditions Enum.map(Auction.condition_options(), &elem(&1, 1))

  @type t :: %__MODULE__{
          title: String.t() | nil,
          description: String.t() | nil,
          starting_price: Decimal.t() | nil,
          min_increment: Decimal.t() | nil,
          duration_minutes: pos_integer() | nil,
          condition: Auction.condition() | nil
        }

  @primary_key false
  embedded_schema do
    field :title, :string
    field :description, :string
    field :starting_price, :decimal
    field :min_increment, :decimal
    field :duration_minutes, :integer
    field :condition, Ecto.Enum, values: @conditions
  end

  @doc """
  The auction lengths a seller can pick, as `{label, minutes}`.
  """
  @spec duration_options() :: [{String.t(), pos_integer()}]
  def duration_options, do: @duration_options

  @doc """
  Validates the form: a title, positive prices in whole cents up to
  $1,000,000, one of `duration_options/0`, and a condition from
  `LetItBid.Auctions.Auction.condition_options/0`.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(form, attrs) do
    form
    |> cast(attrs, @fields)
    |> validate_required(@required_fields)
    |> validate_length(:title, min: 3, max: 80)
    |> validate_price(:starting_price)
    |> validate_price(:min_increment)
    |> validate_inclusion(:duration_minutes, Enum.map(@duration_options, &elem(&1, 1)))
  end

  @doc """
  The attributes for `LetItBid.Auctions.create_auction/2`: prices in cents,
  and `ends_at` the chosen duration after `now`.
  """
  @spec to_auction_attrs(t(), DateTime.t()) :: %{
          title: String.t(),
          description: String.t() | nil,
          starting_price_cents: pos_integer(),
          min_increment_cents: pos_integer(),
          ends_at: DateTime.t(),
          condition: Auction.condition()
        }
  def to_auction_attrs(%__MODULE__{} = form, now) do
    %{
      title: form.title,
      description: form.description,
      starting_price_cents: to_cents(form.starting_price),
      min_increment_cents: to_cents(form.min_increment),
      ends_at: DateTime.add(now, form.duration_minutes, :minute),
      condition: form.condition
    }
  end

  defp validate_price(changeset, field) do
    changeset
    |> validate_number(field, greater_than: 0, less_than_or_equal_to: @max_price)
    |> validate_change(field, fn ^field, price ->
      if whole_cents?(price), do: [], else: [{field, "must be in whole cents"}]
    end)
  end

  defp whole_cents?(price) do
    price
    |> Decimal.round(2)
    |> Decimal.equal?(price)
  end

  defp to_cents(price) do
    price
    |> Decimal.mult(100)
    |> Decimal.to_integer()
  end
end
