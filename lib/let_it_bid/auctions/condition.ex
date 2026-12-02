defmodule LetItBid.Auctions.Condition do
  @moduledoc """
  The condition a seller gives an item, from mint in box to a damaged box.

  It depends on no other module, so schemas and components can read it at
  compile time without recompiling whenever `LetItBid.Auctions.Auction`
  changes.
  """

  @options [
    {"Mint in box", :mint_in_box},
    {"New in box", :new_in_box},
    {"Opened (complete)", :opened_complete},
    {"Loose", :loose},
    {"Damaged box", :damaged_box}
  ]
  @values Enum.map(@options, &elem(&1, 1))

  @type t :: :mint_in_box | :new_in_box | :opened_complete | :loose | :damaged_box

  @doc """
  The conditions a seller can pick, as `{label, value}`, best first.
  """
  @spec options() :: [{String.t(), t()}]
  def options, do: @options

  @doc """
  The condition values, best first.
  """
  @spec values() :: [t()]
  def values, do: @values
end
