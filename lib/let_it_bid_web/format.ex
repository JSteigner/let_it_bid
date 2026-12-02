defmodule LetItBidWeb.Format do
  @moduledoc """
  Display formatting for values stored in their exact form, like money in
  integer cents.
  """

  @doc """
  Formats integer cents as dollars, with thousands separators.
  """
  @spec money(non_neg_integer()) :: String.t()
  def money(cents) when is_integer(cents) and cents >= 0 do
    dollars =
      cents
      |> div(100)
      |> Integer.to_string()
      |> group_thousands()

    remainder =
      cents
      |> rem(100)
      |> Integer.to_string()
      |> String.pad_leading(2, "0")

    "$#{dollars}.#{remainder}"
  end

  @doc """
  Formats a fraction as a percentage with one decimal (`0.8462` is
  `"84.6%"`), or `"—"` when there's no value.
  """
  @spec percent(Decimal.t() | nil) :: String.t()
  def percent(nil), do: "—"

  def percent(%Decimal{} = fraction) do
    fraction
    |> Decimal.mult(100)
    |> Decimal.round(1)
    |> Decimal.to_string(:normal)
    |> Kernel.<>("%")
  end

  @doc """
  Formats a ratio as a multiple with two decimals (`1.46` is `"1.46×"`), or
  `"—"` when there's no value.
  """
  @spec multiple(Decimal.t() | nil) :: String.t()
  def multiple(nil), do: "—"

  def multiple(%Decimal{} = ratio) do
    ratio
    |> Decimal.round(2)
    |> Decimal.to_string(:normal)
    |> Kernel.<>("×")
  end

  defp group_thousands(digits) do
    digits
    |> String.reverse()
    |> String.graphemes()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end
end
