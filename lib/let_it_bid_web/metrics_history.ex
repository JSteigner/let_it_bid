defmodule LetItBidWeb.MetricsHistory do
  @moduledoc """
  Keeps the last 100 points of each LiveDashboard metric, so the dashboard's
  charts open with recent data instead of empty
  (`metrics_history: {LetItBidWeb.MetricsHistory, :data, []}` in the router).

  It attaches a telemetry handler for each metric's event. The handler runs
  in the process that emitted the event and casts the point here, so a bid or
  a query never waits on the history. History is kept in memory on this node
  only, and starts over when the app restarts.
  """

  use GenServer

  alias Telemetry.Metrics

  @max_points 100

  @type point :: %{label: String.t() | nil, measurement: number(), time: integer()}

  @doc """
  Starts the history for `:metrics` (a list of `Telemetry.Metrics` structs).
  `:name` defaults to the module.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    metrics = Keyword.fetch!(opts, :metrics)
    GenServer.start_link(__MODULE__, {name, metrics}, name: name)
  end

  @doc """
  A metric's recent points, oldest first, in the shape LiveDashboard
  expects. `[]` for a metric this history doesn't track.
  """
  @spec data(Metrics.t(), GenServer.server()) :: [point()]
  def data(metric, server \\ __MODULE__) do
    GenServer.call(server, {:data, key(metric)})
  end

  @doc """
  The telemetry handler: turns an event into a point for each of the given
  metrics it belongs to, and sends the points to the history process.
  """
  @spec handle_event([atom()], map(), map(), %{server: GenServer.server(), metrics: [Metrics.t()]}) ::
          :ok
  def handle_event(_event, measurements, metadata, %{server: server, metrics: metrics}) do
    time = System.system_time(:microsecond)

    points =
      for metric <- metrics,
          keep?(metric, metadata, measurements),
          measurement = measure(metric, measurements, metadata),
          not is_nil(measurement) do
        {key(metric), %{label: label(metric, metadata), measurement: measurement, time: time}}
      end

    Enum.each(points, fn {key, point} -> GenServer.cast(server, {:point, key, point}) end)
  end

  @impl true
  def init({name, metrics}) do
    Process.flag(:trap_exit, true)

    # Attached here rather than in handle_continue/2, so the handlers are in
    # place by the time start_link/1 returns: the poller started after this
    # process gets its first measurement recorded.
    handler_ids =
      metrics
      |> Enum.group_by(& &1.event_name)
      |> Enum.map(&attach(name, &1))

    points = Map.new(metrics, &{key(&1), :queue.new()})

    {:ok, %{handler_ids: handler_ids, points: points}}
  end

  @impl true
  def handle_call({:data, key}, _from, state) do
    points =
      state.points
      |> Map.get(key, :queue.new())
      |> :queue.to_list()

    {:reply, points, state}
  end

  @impl true
  def handle_cast({:point, key, point}, state) do
    points = Map.update!(state.points, key, &add_point(&1, point))
    {:noreply, %{state | points: points}}
  end

  @impl true
  def terminate(_reason, state) do
    Enum.each(state.handler_ids, &:telemetry.detach/1)
  end

  defp attach(name, {event, metrics}) do
    id = {__MODULE__, name, event}
    config = %{server: name, metrics: metrics}
    :ok = :telemetry.attach(id, event, &__MODULE__.handle_event/4, config)
    id
  end

  defp key(metric), do: {metric.__struct__, metric.name}

  defp keep?(%{keep: nil}, _metadata, _measurements), do: true

  defp keep?(%{keep: keep}, metadata, _measurements) when is_function(keep, 1),
    do: keep.(metadata)

  defp keep?(%{keep: keep}, metadata, measurements), do: keep.(metadata, measurements)

  defp measure(%Metrics.Counter{}, _measurements, _metadata), do: 1

  defp measure(%{measurement: fun}, measurements, _metadata) when is_function(fun, 1),
    do: fun.(measurements)

  defp measure(%{measurement: fun}, measurements, metadata) when is_function(fun, 2),
    do: fun.(measurements, metadata)

  defp measure(%{measurement: key}, measurements, _metadata), do: measurements[key]

  defp label(%{tags: []}, _metadata), do: nil

  defp label(%{tags: tags, tag_values: tag_values}, metadata) do
    values = tag_values.(metadata)
    Enum.map_join(tags, " ", &values[&1])
  end

  defp add_point(queue, point) do
    point
    |> :queue.in(queue)
    |> drop_oldest()
  end

  defp drop_oldest(queue) do
    if :queue.len(queue) > @max_points, do: :queue.drop(queue), else: queue
  end
end
