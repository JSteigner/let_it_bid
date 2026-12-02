defmodule LetItBid.Reports.KindTest do
  use ExUnit.Case, async: true

  alias LetItBid.Reports.Kind

  describe "values/0" do
    test "lists the house, house bots, demo users and real users" do
      assert Kind.values() == [:house, :house_bot, :demo, :real]
    end
  end
end
