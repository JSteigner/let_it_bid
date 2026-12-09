defmodule LetItBidWeb.MetricsHistoryTest do
  # Each test uses its own history process and its own event names, so the
  # telemetry handlers of concurrent tests never see each other's events.
  use ExUnit.Case, async: true

  import Telemetry.Metrics

  alias LetItBidWeb.MetricsHistory

  test "keeps a metric's points, oldest first", %{test: test} do
    metric = last_value("metrics_history_test.order.value")
    history = start_history(test, [metric])

    for value <- [3, 1, 2] do
      :telemetry.execute([:metrics_history_test, :order], %{value: value})
    end

    points = MetricsHistory.data(metric, history)

    assert Enum.map(points, & &1.measurement) == [3, 1, 2]
    assert Enum.all?(points, &(is_nil(&1.label) and is_integer(&1.time)))
  end

  test "labels each point with its tags, and counts one per event", %{test: test} do
    metric = counter("metrics_history_test.tags.count", tags: [:sold])
    history = start_history(test, [metric])

    :telemetry.execute([:metrics_history_test, :tags], %{}, %{sold: true})
    :telemetry.execute([:metrics_history_test, :tags], %{}, %{sold: false})

    points = MetricsHistory.data(metric, history)

    assert Enum.map(points, &{&1.label, &1.measurement}) == [{"true", 1}, {"false", 1}]
  end

  test "keeps only the last 100 points", %{test: test} do
    metric = last_value("metrics_history_test.cap.value")
    history = start_history(test, [metric])

    for value <- 1..105 do
      :telemetry.execute([:metrics_history_test, :cap], %{value: value})
    end

    measurements =
      metric
      |> MetricsHistory.data(history)
      |> Enum.map(& &1.measurement)

    assert measurements == Enum.to_list(6..105)
  end

  test "has no points for a metric it doesn't track", %{test: test} do
    tracked = last_value("metrics_history_test.tracked.value")
    history = start_history(test, [tracked])

    :telemetry.execute([:metrics_history_test, :tracked], %{value: 1})

    untracked = last_value("metrics_history_test.untracked.value")
    assert MetricsHistory.data(untracked, history) == []
  end

  test "detaches its handlers when it stops", %{test: test} do
    _history = start_history(test, [last_value("metrics_history_test.stop.value")])

    :ok = stop_supervised(test)

    assert :telemetry.list_handlers([:metrics_history_test, :stop]) == []
  end

  defp start_history(name, metrics) do
    start_supervised!({MetricsHistory, name: name, metrics: metrics}, id: name)
    name
  end
end
