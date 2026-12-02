defmodule LetItBid.Auctions.AuctionFormTest do
  use LetItBid.DataCase, async: true

  alias LetItBid.Auctions.{AuctionForm, Condition}

  describe "duration_options/0" do
    test "offers 5 minutes, 15 minutes, 1 hour and 1 day" do
      minutes = Enum.map(AuctionForm.duration_options(), &elem(&1, 1))

      assert minutes == [5, 15, 60, 1_440]
    end
  end

  describe "changeset/2" do
    test "is valid with a title, prices and a duration" do
      assert changeset(%{}).valid?
    end

    test "requires a title, both prices, a duration and a condition" do
      changeset = AuctionForm.changeset(%AuctionForm{}, %{})

      assert %{
               title: ["can't be blank"],
               starting_price: ["can't be blank"],
               min_increment: ["can't be blank"],
               duration_minutes: ["can't be blank"],
               condition: ["can't be blank"]
             } = errors_on(changeset)
    end

    test "only accepts the listed conditions" do
      assert %{condition: ["is invalid"]} = errors_on(changeset(%{"condition" => "like_new"}))
    end

    test "accepts every condition" do
      accepted =
        Enum.filter(Condition.values(), fn condition ->
          changeset(%{"condition" => Atom.to_string(condition)}).valid?
        end)

      assert accepted == Condition.values()
    end

    test "requires a title of 3 to 80 characters" do
      assert %{title: ["should be at least 3 character(s)"]} =
               errors_on(changeset(%{"title" => "ab"}))

      assert %{title: ["should be at most 80 character(s)"]} =
               errors_on(changeset(%{"title" => String.duplicate("a", 81)}))
    end

    test "requires positive prices" do
      changeset = changeset(%{"starting_price" => "0", "min_increment" => "-1"})

      assert %{
               starting_price: ["must be greater than 0"],
               min_increment: ["must be greater than 0"]
             } =
               errors_on(changeset)
    end

    test "caps prices at $1,000,000" do
      errors =
        %{"starting_price" => "1000000.01", "min_increment" => "1000000"}
        |> changeset()
        |> errors_on()

      assert %{starting_price: ["must be less than or equal to 1000000"]} = errors
      refute Map.has_key?(errors, :min_increment)
    end

    test "rejects fractions of a cent" do
      errors =
        %{"starting_price" => "12.345", "min_increment" => "0.5"}
        |> changeset()
        |> errors_on()

      assert %{starting_price: ["must be in whole cents"]} = errors
      refute Map.has_key?(errors, :min_increment)
    end

    test "only accepts the offered durations" do
      assert %{duration_minutes: ["is invalid"]} =
               errors_on(changeset(%{"duration_minutes" => "7"}))
    end
  end

  describe "to_auction_attrs/2" do
    setup do
      %{now: DateTime.utc_now()}
    end

    test "converts dollars to integer cents", %{now: now} do
      attrs = to_attrs(%{"starting_price" => "12.5", "min_increment" => "0.05"}, now)

      assert attrs.starting_price_cents == 1_250
      assert attrs.min_increment_cents == 5
    end

    test "sets ends_at the chosen duration after now", %{now: now} do
      attrs = to_attrs(%{"duration_minutes" => "15"}, now)

      assert attrs.ends_at == DateTime.add(now, 15, :minute)
    end

    test "keeps the title, description and condition", %{now: now} do
      attrs =
        to_attrs(
          %{"title" => "Vintage radio", "description" => "Still works", "condition" => "loose"},
          now
        )

      assert %{title: "Vintage radio", description: "Still works", condition: :loose} = attrs
    end
  end

  defp changeset(overrides) do
    AuctionForm.changeset(%AuctionForm{}, valid_params(overrides))
  end

  defp to_attrs(overrides, now) do
    {:ok, form} =
      overrides
      |> changeset()
      |> apply_action(:insert)

    AuctionForm.to_auction_attrs(form, now)
  end

  defp valid_params(overrides) do
    Map.merge(
      %{
        "title" => "Brass telescope",
        "starting_price" => "10.00",
        "min_increment" => "1.00",
        "duration_minutes" => "60",
        "condition" => "new_in_box"
      },
      overrides
    )
  end
end
