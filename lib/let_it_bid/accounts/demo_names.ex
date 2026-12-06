defmodule LetItBid.Accounts.DemoNames do
  @moduledoc """
  Fun names for demo users, a color and an animal ("Teal Otter"), so several
  demo users bidding at once can be told apart. Names aren't unique: there
  are a few hundred combinations, picked at random.
  """

  @colors ~w[
    Amber Aqua Azure Beige Bronze Cherry Cobalt Copper Coral Crimson
    Cyan Emerald Ginger Gold Indigo Ivory Jade Lavender Lemon Lilac
    Lime Magenta Maroon Mint Navy Olive Peach Plum Ruby Saffron
    Scarlet Silver Teal Violet
  ]

  @animals ~w[
    Badger Beaver Bison Camel Cheetah Cobra Crane Dolphin Falcon Ferret
    Flamingo Fox Gecko Heron Ibis Jaguar Koala Lemur Lynx Marmot
    Meerkat Moose Narwhal Ocelot Otter Owl Panda Parrot Puffin Raccoon
    Seal Sloth Toucan Walrus Wombat Yak
  ]

  @doc """
  The colors names are made from.
  """
  @spec colors() :: [String.t()]
  def colors, do: @colors

  @doc """
  The animals names are made from.
  """
  @spec animals() :: [String.t()]
  def animals, do: @animals

  @doc """
  A random name: a color and an animal, such as "Teal Otter".
  """
  @spec random() :: String.t()
  def random, do: "#{Enum.random(@colors)} #{Enum.random(@animals)}"
end
