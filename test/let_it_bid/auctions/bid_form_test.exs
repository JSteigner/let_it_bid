defmodule LetItBid.Auctions.BidFormTest do
  use LetItBid.DataCase, async: true

  alias LetItBid.Auctions.BidForm

  describe "changeset/2" do
    test "is valid with a positive amount in whole cents" do
      assert changeset("12.50").valid?
    end

    test "requires an amount" do
      assert %{amount: ["can't be blank"]} = errors(nil)
    end

    test "requires a positive amount" do
      assert %{amount: ["must be greater than 0"]} = errors("0")
    end

    test "caps the amount at $1,000,000" do
      assert %{amount: ["must be less than or equal to 1000000"]} = errors("1000000.01")
    end

    test "rejects fractions of a cent" do
      assert %{amount: ["must be in whole cents"]} = errors("12.345")
    end
  end

  describe "dollars/1" do
    test "shows cents as dollars with two decimals" do
      assert BidForm.dollars(1_600) == "16.00"
      assert BidForm.dollars(1_255) == "12.55"
      assert BidForm.dollars(5) == "0.05"
    end
  end

  describe "amount_cents/1" do
    test "converts dollars to integer cents" do
      {:ok, form} =
        "12.5"
        |> changeset()
        |> apply_action(:insert)

      assert BidForm.amount_cents(form) == 1_250
    end
  end

  defp changeset(amount), do: BidForm.changeset(%BidForm{}, %{"amount" => amount})

  defp errors(amount) do
    amount
    |> changeset()
    |> errors_on()
  end
end
