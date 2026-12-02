defmodule LetItBid.Reports.Kind do
  @moduledoc """
  Who a user is in reports: the house (the house seller and its archive),
  one of the house bots, a demo user, or a real user.

  It depends on no other module, so the report schemas can read `values/0`
  at compile time without recompiling whenever `LetItBid.Reports` changes.
  """

  @values ~w[house house_bot demo real]a

  @type t :: :house | :house_bot | :demo | :real

  @doc """
  The kinds of user reports tell apart.
  """
  @spec values() :: [t()]
  def values, do: @values
end
