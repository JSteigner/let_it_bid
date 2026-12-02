defmodule LetItBidWeb.ReportsLive.Index do
  @moduledoc """
  The reports page: headline numbers, the last 8 weeks of sales and the top
  bidders, all from `LetItBid.Reports`. It reloads when an auction closes or
  a server starts. The markup is in `index.html.heex`.
  """

  use LetItBidWeb, :live_view

  alias LetItBid.{Auctions, Reports}
  alias LetItBidWeb.Format

  # Events that can't change a report on closed auctions.
  @ignored_events ~w[auction_created auction_extended bid_placed]a

  # Loads in both renders: four small queries, so the first HTML already has
  # the numbers. Only the subscription waits for the connected process.
  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: :ok = Auctions.subscribe_all()

    socket =
      socket
      |> stream_configure(:weeks, dom_id: &"week-#{&1.week}")
      |> stream_configure(:bidders, dom_id: &"bidder-#{&1.bidder_id}")
      |> load_reports()

    {:ok, socket}
  end

  @impl true
  def handle_info({event, _payload}, socket) when event in [:auction_closed, :server_started],
    do: {:noreply, load_reports(socket)}

  def handle_info(event, socket) when elem(event, 0) in @ignored_events,
    do: {:noreply, socket}

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :any, required: true

  defp stat(assigns) do
    ~H"""
    <div class="rounded-box bg-base-200 p-4">
      <p class="text-sm text-base-content/60">{@label}</p>
      <p id={@id} class="mt-1 text-2xl font-bold tabular-nums">{@value}</p>
    </div>
    """
  end

  defp load_reports(socket) do
    weeks = Reports.recent_weeks(8)

    socket
    |> assign(headline: Reports.headline(), best_week_gmv: best_gmv(weeks))
    |> stream(:weeks, weeks, reset: true)
    |> stream(:bidders, Reports.top_bidders(5), reset: true)
  end

  defp best_gmv(weeks) do
    weeks
    |> Enum.map(& &1.gmv_cents)
    |> Enum.max(fn -> 0 end)
  end

  # The week's GMV as a share of the best week's, for its bar.
  defp bar_width(_gmv_cents, 0), do: 0
  defp bar_width(gmv_cents, best_gmv_cents), do: div(gmv_cents * 100, best_gmv_cents)

  defp week_label(week), do: Calendar.strftime(week, "%b %-d")

  defp average(nil), do: "—"
  defp average(average), do: Decimal.to_string(average, :normal)
end
