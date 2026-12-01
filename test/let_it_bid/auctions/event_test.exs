defmodule LetItBid.Auctions.EventTest do
  use LetItBid.DataCase, async: true

  alias LetItBid.Auctions.Event

  describe "changeset/2" do
    test "is valid with a type and data" do
      changeset = Event.changeset(%Event{}, %{type: :extended, data: %{"ends_at" => "later"}})

      assert changeset.valid?
    end

    test "requires a type" do
      errors =
        %Event{}
        |> Event.changeset(%{})
        |> errors_on()

      assert %{type: ["can't be blank"]} = errors
    end

    test "only accepts the known types" do
      errors =
        %Event{}
        |> Event.changeset(%{type: "refunded"})
        |> errors_on()

      assert %{type: ["is invalid"]} = errors
    end

    test "doesn't cast the auction" do
      changeset = Event.changeset(%Event{}, %{type: :closed, auction_id: 5})

      refute Map.has_key?(changeset.changes, :auction_id)
    end
  end
end
