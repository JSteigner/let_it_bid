defmodule LetItBid.Reports.ChartQueriesTest do
  # Creates a role, which is cluster-wide, so it doesn't run alongside other
  # tests. The sandbox rolls the role back.
  use LetItBid.DataCase, async: false

  alias LetItBid.Reports.{Chart, History, Reader}

  @reader "reports_reader_chart_test"
  @now ~U[2026-11-30 12:00:00.000000Z]

  test "every chart's query runs as the reader and returns rows" do
    :ok = Reader.ensure(@reader, "chart-secret")
    {:ok, _seeded} = History.seed(days: 14, seed: 1, now: @now)

    problems =
      Chart.all()
      |> Enum.map(fn chart -> {chart.name, as_role(@reader, chart.query)} end)
      |> Enum.flat_map(&problem/1)

    assert problems == []
  end

  defp problem({_name, {:ok, %{num_rows: rows}}}) when rows > 0, do: []
  defp problem({name, {:ok, _empty}}), do: [{name, :no_rows}]
  defp problem({name, {:error, error}}), do: [{name, Exception.message(error)}]
end
