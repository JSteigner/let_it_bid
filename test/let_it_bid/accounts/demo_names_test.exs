defmodule LetItBid.Accounts.DemoNamesTest do
  use ExUnit.Case, async: true

  alias LetItBid.Accounts.DemoNames

  describe "random/0" do
    test "is a color and an animal from the lists" do
      assert [color, animal] = String.split(DemoNames.random(), " ")
      assert color in DemoNames.colors()
      assert animal in DemoNames.animals()
    end

    test "varies from name to name" do
      names = MapSet.new(1..20, fn _ -> DemoNames.random() end)

      assert MapSet.size(names) > 1
    end
  end

  describe "colors/0 and animals/0" do
    test "are single capitalized words with no repeats" do
      for words <- [DemoNames.colors(), DemoNames.animals()] do
        assert words == Enum.uniq(words)
        assert Enum.all?(words, &(&1 =~ ~r/^[A-Z][a-z]+$/))
      end
    end
  end
end
