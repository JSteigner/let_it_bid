defmodule LetItBidWeb.AuctionLive.ShowTest do
  use LetItBidWeb.ConnCase, async: true

  alias LetItBid.Demo

  describe "the room" do
    test "shows the auction's title, condition, seller, price and countdown", %{conn: conn} do
      seller = user_fixture(email: "maria.s@example.com")

      auction =
        auction_fixture(
          seller: seller,
          title: "Midnight Bunny vinyl figure",
          condition: :mint_in_box,
          starting_price_cents: 6_500
        )

      {:ok, lv, _html} = live(conn, ~p"/auctions/#{auction.id}")

      assert has_element?(lv, "#auction-title", "Midnight Bunny vinyl figure")
      assert has_element?(lv, "#auction-condition", "Mint in box")
      assert has_element?(lv, "#auction-seller", "maria.s")
      assert has_element?(lv, "#auction-price", "$65.00")
      assert has_element?(lv, ~s|#auction-countdown[phx-hook="Countdown"]|)
    end

    test "names the high bidder under the price", %{conn: conn} do
      auction = auction_fixture()
      bid_fixture(auction, amount_cents: 1_500, bidder: user_fixture(email: "bo@example.com"))

      {:ok, lv, _html} = live(conn, ~p"/auctions/#{auction.id}")

      assert has_element?(lv, "#auction-high-bidder", "High bidder: bo")
    end

    test "names no high bidder before anyone bids", %{conn: conn} do
      auction = auction_fixture()

      {:ok, lv, _html} = live(conn, ~p"/auctions/#{auction.id}")

      refute has_element?(lv, "#auction-high-bidder")
    end

    test "marks a house bidder as a bot", %{conn: conn} do
      auction = auction_fixture()
      [bot | _others] = Demo.house_bidders!()
      bid = bid_fixture(auction, bidder: bot)

      {:ok, lv, _html} = live(conn, ~p"/auctions/#{auction.id}")

      assert has_element?(lv, "#bids-#{bid.id}", "vinyl.vault (bot)")
      assert has_element?(lv, "#auction-high-bidder", "vinyl.vault (bot)")
    end

    test "lists the bids, highest first, with bidder names", %{conn: conn} do
      auction = auction_fixture()

      low =
        bid_fixture(auction, amount_cents: 1_200, bidder: user_fixture(email: "ann@example.com"))

      high =
        bid_fixture(auction, amount_cents: 1_500, bidder: user_fixture(email: "bo@example.com"))

      {:ok, lv, _html} = live(conn, ~p"/auctions/#{auction.id}")

      assert has_element?(lv, "#bids-#{high.id}", "bo")
      assert has_element?(lv, "#bids-#{high.id}", "$15.00")
      assert has_element?(lv, "#bids-#{low.id}", "ann")
      assert has_element?(lv, "#bids-#{high.id} ~ #bids-#{low.id}")
    end

    test "counts the people watching", %{conn: conn} do
      auction = auction_fixture()

      {:ok, lv, _html} = live(conn, ~p"/auctions/#{auction.id}")

      assert has_element?(lv, "#auction-viewers", "1 watching")
    end

    test "sends you home for an auction that doesn't exist", %{conn: conn} do
      result = live(conn, ~p"/auctions/0")
      assert {:error, {:live_redirect, %{to: "/"}}} = result

      {:ok, home, _html} = follow_redirect(result, conn)
      assert has_element?(home, "#flash-error", "That auction doesn't exist.")

      assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, "/auctions/not-a-number")
    end
  end

  describe "the bid panel" do
    test "asks visitors to log in or try the demo", %{conn: conn} do
      auction = auction_fixture()

      {:ok, lv, _html} = live(conn, ~p"/auctions/#{auction.id}")

      assert has_element?(lv, "#bid-panel #demo-login-form")
      refute has_element?(lv, "#bid-form")
    end

    test "tells sellers it's their own auction", %{conn: conn} do
      seller = user_fixture()
      auction = auction_fixture(seller: seller)

      {:ok, lv, _html} =
        conn
        |> log_in_user(seller)
        |> live(~p"/auctions/#{auction.id}")

      assert has_element?(lv, "#bid-panel", "This is your auction")
      refute has_element?(lv, "#bid-form")
    end

    test "offers a bid form prefilled with the minimum, and a crash button", %{conn: conn} do
      auction = auction_fixture(starting_price_cents: 1_000, min_increment_cents: 100)
      bid_fixture(auction, amount_cents: 1_500)

      {:ok, lv, _html} =
        conn
        |> log_in_user(user_fixture())
        |> live(~p"/auctions/#{auction.id}")

      assert has_element?(lv, ~s|#bid-form input[name="bid_form[amount]"][value="16.00"]|)
      assert has_element?(lv, "#bid-minimum-button", "Bid $16.00")
      assert has_element?(lv, "#crash-button")
    end

    test "shows errors as the bidder types", %{conn: conn} do
      auction = auction_fixture()

      {:ok, lv, _html} =
        conn
        |> log_in_user(user_fixture())
        |> live(~p"/auctions/#{auction.id}")

      lv
      |> form("#bid-form", bid_form: %{amount: "12.345"})
      |> render_change()

      assert has_element?(lv, "#bid-form", "must be in whole cents")
    end

    test "keeps an invalid bid in the form, with its error, when submitted", %{conn: conn} do
      auction = auction_fixture()

      {:ok, lv, _html} =
        conn
        |> log_in_user(user_fixture())
        |> live(~p"/auctions/#{auction.id}")

      lv
      |> form("#bid-form", bid_form: %{amount: "12.345"})
      |> render_submit()

      assert has_element?(lv, ~s|#bid-form input[name="bid_form[amount]"][value="12.345"]|)
      assert has_element?(lv, "#bid-form", "must be in whole cents")
    end

    test "says so when you crash an auction whose server isn't running", %{conn: conn} do
      auction = auction_fixture()

      {:ok, lv, _html} =
        conn
        |> log_in_user(user_fixture())
        |> live(~p"/auctions/#{auction.id}")

      lv
      |> element("#crash-button")
      |> render_click()

      assert has_element?(lv, "#flash-error", "This auction's server isn't running.")
    end

    test "shows who won a closed auction", %{conn: conn} do
      auction = auction_fixture(status: :closed)
      bid_fixture(auction, amount_cents: 2_000, bidder: user_fixture(email: "cy@example.com"))

      {:ok, lv, _html} = live(conn, ~p"/auctions/#{auction.id}")

      assert has_element?(lv, "#auction-result", "Sold for $20.00 to cy")
      refute has_element?(lv, "#bid-form")
    end

    test "labels a closed auction's price as the winning bid and says it ended",
         %{conn: conn} do
      auction = auction_fixture(status: :closed)
      bid_fixture(auction, amount_cents: 2_000)

      {:ok, lv, _html} = live(conn, ~p"/auctions/#{auction.id}")

      assert has_element?(lv, "#auction-price + p", "winning bid")
      assert has_element?(lv, "#auction-high-bidder", "Winner:")
      assert has_element?(lv, "#auction-ended", "Ended")
      refute has_element?(lv, "#auction-countdown")
    end

    test "says when a closed auction had no bids", %{conn: conn} do
      auction = auction_fixture(status: :closed)

      {:ok, lv, _html} = live(conn, ~p"/auctions/#{auction.id}")

      assert has_element?(lv, "#auction-result", "Ended with no bids")
    end
  end
end
