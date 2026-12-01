defmodule LetItBidWeb.AuctionLive.NewTest do
  use LetItBidWeb.ConnCase, async: true

  describe "logged out" do
    test "redirects to log in", %{conn: conn} do
      assert {:error, {:redirect, %{to: path}}} = live(conn, ~p"/auctions/new")
      assert path == ~p"/users/log-in"
    end
  end

  describe "logged in" do
    setup :register_and_log_in_user

    test "shows the form with the duration choices", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/auctions/new")

      assert has_element?(lv, ~s|#auction-form input[name="auction_form[title]"]|)
      assert has_element?(lv, ~s|#auction-form textarea[name="auction_form[description]"]|)
      assert has_element?(lv, ~s|#auction-form input[name="auction_form[starting_price]"]|)
      assert has_element?(lv, ~s|#auction-form input[name="auction_form[min_increment]"]|)
      assert has_element?(lv, ~s|#auction-form option[value="15"]|, "15 minutes")

      assert has_element?(
               lv,
               ~s|#auction-form select[name="auction_form[condition]"] option[value="mint_in_box"]|,
               "Mint in box"
             )
    end

    test "shows errors as the seller types", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/auctions/new")

      lv
      |> form("#auction-form", auction_form: %{title: "ab"})
      |> render_change()

      assert has_element?(lv, "#auction-form", "should be at least 3 character(s)")
    end

    test "doesn't save an invalid form, and shows its errors", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/auctions/new")

      lv
      |> form("#auction-form", auction_form: %{title: ""})
      |> render_submit()

      assert has_element?(lv, "#auction-form", "can't be blank")
      assert LetItBid.Auctions.list_open_auctions() == []
    end
  end
end
