defmodule LetItBid.Auctions.BidForm do
  @moduledoc """
  The bid form, as a bidder fills it in: an amount in dollars.
  `amount_cents/1` turns a valid form into the integer cents
  `LetItBid.Auctions.place_bid/3` takes.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @required_fields ~w[amount]a

  @max_amount 1_000_000

  @type t :: %__MODULE__{amount: Decimal.t() | nil}

  @primary_key false
  embedded_schema do
    field :amount, :decimal
  end

  @doc """
  Validates the form: a positive amount in whole cents, up to $1,000,000.
  Whether it's high enough is up to the auction (see `LetItBid.Auctions.Rules`).
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(form, attrs) do
    form
    |> cast(attrs, @required_fields)
    |> validate_required(@required_fields)
    |> validate_number(:amount, greater_than: 0, less_than_or_equal_to: @max_amount)
    |> validate_change(:amount, fn :amount, amount ->
      if whole_cents?(amount), do: [], else: [amount: "must be in whole cents"]
    end)
  end

  @doc ~S|An amount in cents as the form shows it: 1600 becomes "16.00".|
  @spec dollars(pos_integer()) :: String.t()
  def dollars(cents) do
    cents
    |> Decimal.new()
    |> Decimal.div(100)
    |> Decimal.round(2)
    |> Decimal.to_string(:normal)
  end

  @doc "The amount in integer cents."
  @spec amount_cents(t()) :: pos_integer()
  def amount_cents(%__MODULE__{amount: amount}) do
    amount
    |> Decimal.mult(100)
    |> Decimal.to_integer()
  end

  defp whole_cents?(amount) do
    amount
    |> Decimal.round(2)
    |> Decimal.equal?(amount)
  end
end
