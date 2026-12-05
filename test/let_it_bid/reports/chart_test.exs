defmodule LetItBid.Reports.ChartTest do
  use ExUnit.Case, async: true

  alias LetItBid.Reports.Chart

  describe "parse/1" do
    test "reads the name, the display and the query" do
      contents = """
      -- name: Weekly GMV
      -- display: bar
      SELECT week, gmv_cents / 100.0 AS gmv
      FROM reporting.weekly_sales
      """

      assert {:ok, chart} = Chart.parse(contents)

      assert chart == %Chart{
               name: "Weekly GMV",
               display: :bar,
               query: "SELECT week, gmv_cents / 100.0 AS gmv\nFROM reporting.weekly_sales"
             }
    end

    test "needs a name line first" do
      assert {:error, :missing_name} = Chart.parse("-- display: bar\nSELECT 1\n")
    end

    test "needs a display line second" do
      assert {:error, :missing_display} = Chart.parse("-- name: Weekly GMV\nSELECT 1\n")
    end

    test "only knows Metabase's scalar, bar, line, pie and table displays" do
      assert {:error, {:unknown_display, "donut"}} =
               Chart.parse("-- name: Weekly GMV\n-- display: donut\nSELECT 1\n")
    end
  end

  describe "all/0" do
    test "reads every chart file, in file-name order" do
      names = Enum.map(Chart.all(), & &1.name)

      assert names == [
               "Auctions closed",
               "Sell-through",
               "GMV",
               "Weekly GMV",
               "Sell-through by week",
               "Median price lift by week",
               "Price lift by condition",
               "Last-minute bids and extensions by week",
               "Server restarts per day",
               "Bids by bidder kind",
               "Top bidders"
             ]
    end
  end
end
