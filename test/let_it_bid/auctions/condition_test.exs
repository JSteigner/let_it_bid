defmodule LetItBid.Auctions.ConditionTest do
  use ExUnit.Case, async: true

  alias LetItBid.Auctions.Condition

  describe "options/0" do
    test "labels each condition, best first" do
      assert Condition.options() == [
               {"Mint in box", :mint_in_box},
               {"New in box", :new_in_box},
               {"Opened (complete)", :opened_complete},
               {"Loose", :loose},
               {"Damaged box", :damaged_box}
             ]
    end
  end

  describe "values/0" do
    test "lists the condition values, best first" do
      assert Condition.values() == [
               :mint_in_box,
               :new_in_box,
               :opened_complete,
               :loose,
               :damaged_box
             ]
    end
  end
end
