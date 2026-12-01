defmodule LetItBidWeb.AuctionLive.NewCreateTest do
  # Not async: creating an auction starts its server, which needs the shared sandbox.
  use LetItBidWeb.ConnCase, async: false

  setup :register_and_log_in_user

  setup do
    on_exit(&stop_auction_servers/0)
  end

  test "listing an item goes to the home page, where it's shown", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/auctions/new")

    result =
      lv
      |> form("#auction-form",
        auction_form: %{
          title: "Brass telescope",
          starting_price: "12.50",
          min_increment: "1",
          duration_minutes: "15",
          condition: "mint_in_box"
        }
      )
      |> render_submit()

    assert {:error, {:live_redirect, %{to: "/"}}} = result

    {:ok, home, _html} = follow_redirect(result, conn)
    assert [auction] = LetItBid.Auctions.list_open_auctions()
    assert has_element?(home, "#flash-info", "Your item is listed")
    assert has_element?(home, "#auctions-#{auction.id}", "Brass telescope")
    assert has_element?(home, "#auctions-#{auction.id}", "$12.50")
    assert has_element?(home, "#auctions-#{auction.id}-condition", "Mint in box")
  end
end
