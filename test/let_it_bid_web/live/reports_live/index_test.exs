defmodule LetItBidWeb.ReportsLive.IndexTest do
  use LetItBidWeb.ConnCase, async: true

  alias LetItBid.Demo

  describe "the reports page" do
    test "shows the headline numbers to anyone, logged in or not", %{conn: conn} do
      closed_auction_fixture([], [{user_fixture(), 1_000, 200}, {user_fixture(), 1_500, 100}])
      closed_auction_fixture()

      {:ok, lv, _html} = live(conn, ~p"/reports")

      assert has_element?(lv, "#headline-closed", "2")
      assert has_element?(lv, "#headline-sell-through", "50.0%")
      assert has_element?(lv, "#headline-gmv", "$15.00")
      assert has_element?(lv, "#headline-avg-bids", "1.00")
      assert has_element?(lv, "#headline-restarts", "0")
      refute has_element?(lv, "#reports-empty")
    end

    test "lists the last 8 weeks, oldest first", %{conn: conn} do
      now = DateTime.utc_now()

      weeks =
        for weeks_ago <- 0..8 do
          ends_at = DateTime.add(now, -weeks_ago * 7, :day)
          closed_auction_fixture(ends_at: ends_at)

          ends_at
          |> DateTime.to_date()
          |> Date.beginning_of_week()
        end

      {:ok, lv, _html} = live(conn, ~p"/reports")

      # The whole page: a <tbody> rendered on its own parses without its rows.
      row_ids =
        lv
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#weekly-sales tr")
        |> LazyHTML.attribute("id")

      expected =
        weeks
        |> Enum.take(8)
        |> Enum.reverse()
        |> Enum.map(&"week-#{&1}")

      assert row_ids == expected
    end

    test "shows the week's sales, sell-through and price lift", %{conn: conn} do
      ends_at = DateTime.add(DateTime.utc_now(), -1, :hour)

      closed_auction_fixture([ends_at: ends_at, starting_price_cents: 1_000], [
        {user_fixture(), 1_500, 100}
      ])

      week =
        ends_at
        |> DateTime.to_date()
        |> Date.beginning_of_week()

      {:ok, lv, _html} = live(conn, ~p"/reports")

      label = Calendar.strftime(week, "%b %-d")

      assert has_element?(lv, "#week-#{week}", label)
      assert has_element?(lv, "#week-#{week}", "$15.00")
      assert has_element?(lv, "#week-#{week}", "100.0%")
      assert has_element?(lv, "#week-#{week}", "1.50×")
      assert has_element?(lv, ~s|#week-#{week} [style="width: 100%"]|)
    end

    test "sizes each week's GMV bar against the best week", %{conn: conn} do
      now = DateTime.utc_now()
      bidder = user_fixture()
      # Exactly a week apart, so the two never land in the same week (an hour
      # ago is still last week in the first hour of Monday, UTC).
      this_week = now
      last_week = DateTime.add(now, -7, :day)
      two_weeks_ago = DateTime.add(now, -14, :day)
      closed_auction_fixture([ends_at: this_week], [{bidder, 4_000, 100}])
      closed_auction_fixture([ends_at: last_week], [{bidder, 1_000, 100}])
      closed_auction_fixture(ends_at: two_weeks_ago)

      {:ok, lv, _html} = live(conn, ~p"/reports")

      assert has_element?(lv, ~s|#week-#{week_of(this_week)} [style="width: 100%"]|)
      assert has_element?(lv, ~s|#week-#{week_of(last_week)} [style="width: 25%"]|)
      assert has_element?(lv, ~s|#week-#{week_of(two_weeks_ago)} [style="width: 0%"]|)
    end

    test "draws empty bars when no week has sales", %{conn: conn} do
      ends_at = DateTime.add(DateTime.utc_now(), -1, :hour)
      closed_auction_fixture(ends_at: ends_at)

      {:ok, lv, _html} = live(conn, ~p"/reports")

      assert has_element?(lv, ~s|#week-#{week_of(ends_at)} [style="width: 0%"]|)
    end

    test "lists the top 5 bidders, most wins first", %{conn: conn} do
      [bot | _others] = Demo.house_bidders!()
      users = for _n <- 1..5, do: user_fixture()
      bidders = [bot | users]

      for {bidder, wins} <- Enum.zip(bidders, 6..1//-1), _win <- 1..wins do
        closed_auction_fixture([], [{bidder, 1_000, 100}])
      end

      {:ok, lv, _html} = live(conn, ~p"/reports")

      assert has_element?(lv, "#top-bidders #bidder-#{bot.id}", "vinyl.vault (bot)")
      assert has_element?(lv, "#top-bidders #bidder-#{bot.id}", "6")

      for shown <- Enum.take(users, 4) do
        assert has_element?(lv, "#top-bidders #bidder-#{shown.id}")
      end

      refute has_element?(lv, "#top-bidders #bidder-#{List.last(users).id}")
    end

    test "says when nothing has closed yet", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/reports")

      assert has_element?(lv, "#reports-empty")
      assert has_element?(lv, "#headline-closed", "0")
      assert has_element?(lv, "#headline-sell-through", "—")
      assert has_element?(lv, "#headline-avg-bids", "—")
    end
  end

  test "the site header links to the reports", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/")

    assert has_element?(lv, ~s|#reports-link[href="/reports"]|)
  end

  defp week_of(datetime) do
    datetime
    |> DateTime.to_date()
    |> Date.beginning_of_week()
  end
end
