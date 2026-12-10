defmodule LetItBidWeb.AuctionLive.Show do
  @moduledoc """
  The auction room: the live price and countdown, the bid history, a viewer
  count, and bidding for logged-in users. The markup is in `show.html.heex`
  and `LetItBidWeb.BidComponents`.
  """

  use LetItBidWeb, :live_view

  import LetItBidWeb.BidComponents

  alias LetItBid.{Auctions, Clock}
  alias LetItBidWeb.{Format, Presence}

  # The first, disconnected render shows only the layout. The room is fetched
  # once, by the connected (long-lived) process, which also subscribes and
  # counts as a viewer.
  @impl true
  def mount(params, _session, socket) do
    if connected?(socket),
      do: {:ok, open_room(socket, params)},
      else: {:ok, assign(socket, auction: nil)}
  end

  @impl true
  def handle_event("validate", %{"bid_form" => params}, socket) do
    form =
      params
      |> Auctions.change_bid_form()
      |> to_form(action: :validate)

    {:noreply, assign(socket, form: form)}
  end

  def handle_event("bid", %{"bid_form" => params}, socket) do
    result =
      Auctions.place_bid_from_form(socket.assigns.current_scope, auction_id(socket), params)

    {:noreply, bid_result(socket, result)}
  end

  def handle_event("bid_minimum", _params, socket) do
    %{current_scope: scope, minimum_cents: minimum} = socket.assigns
    result = Auctions.place_bid(scope, auction_id(socket), minimum)
    {:noreply, bid_result(socket, result)}
  end

  def handle_event("crash", _params, socket) do
    result = Auctions.crash_server(socket.assigns.current_scope, auction_id(socket))
    {:noreply, crash_result(socket, result)}
  end

  # Hiding the banner early leaves its timer running; the timer's ref no
  # longer matches, so it's ignored when it fires.
  def handle_event("dismiss_restart", _params, socket),
    do: {:noreply, assign(socket, restarted?: false, restart_ref: nil)}

  @impl true
  def handle_info({:bid_placed, _bid}, socket), do: {:noreply, refresh(socket)}
  # Bidders in the room hear how it went as the auction closes.
  def handle_info({:auction_closed, _auction}, socket) do
    {:ok, room} =
      socket
      |> auction_id()
      |> Auctions.fetch_room()

    outcome = Auctions.bidder_outcome(room, socket.assigns.current_scope)

    socket =
      socket
      |> assign_room(room)
      |> outcome_flash(outcome)

    {:noreply, socket}
  end

  def handle_info({:auction_extended, _id, ends_at}, socket) do
    auction = %{socket.assigns.auction | ends_at: ends_at}
    {:noreply, assign(socket, auction: auction)}
  end

  def handle_info({:server_started, _id}, socket), do: {:noreply, show_restart_banner(socket)}

  def handle_info({:hide_restart_banner, ref}, %{assigns: %{restart_ref: ref}} = socket),
    do: {:noreply, assign(socket, restarted?: false, restart_ref: nil)}

  def handle_info({:hide_restart_banner, _stale_ref}, socket), do: {:noreply, socket}

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket) do
    viewer_count =
      socket
      |> auction_id()
      |> Presence.viewer_count()

    {:noreply, assign(socket, viewer_count: viewer_count)}
  end

  defp open_room(socket, %{"id" => id_param}) do
    with {:ok, id} <- parse_id(id_param),
         {:ok, room} <- Auctions.fetch_room(id) do
      :ok = join(id)

      socket
      |> assign(restarted?: false, restart_ref: nil, viewer_count: Presence.viewer_count(id))
      |> assign_room(room)
    else
      _not_found -> not_found(socket)
    end
  end

  defp parse_id(param) when is_binary(param) do
    case Integer.parse(param) do
      {id, ""} -> {:ok, id}
      _other -> :error
    end
  end

  defp not_found(socket) do
    socket
    |> put_flash(:error, "That auction doesn't exist.")
    |> push_navigate(to: ~p"/")
  end

  defp join(auction_id) do
    :ok = Auctions.subscribe(auction_id)
    Presence.track_viewer(auction_id)
  end

  defp assign_room(socket, room) do
    form =
      room.minimum_cents
      |> Auctions.new_bid_form()
      |> to_form()

    socket
    |> assign(auction: room.auction, top_bid: room.top_bid, minimum_cents: room.minimum_cents)
    |> assign(form: form)
    |> stream(:bids, room.bids, reset: true)
  end

  defp refresh(socket) do
    {:ok, room} =
      socket
      |> auction_id()
      |> Auctions.fetch_room()

    assign_room(socket, room)
  end

  defp bid_result(socket, {:ok, _bid}), do: refresh(socket)

  # The auction was deleted (demo cleanup) while the room was open.
  defp bid_result(socket, {:error, :not_found}), do: not_found(socket)

  defp bid_result(socket, {:error, reason}) when is_atom(reason) do
    socket = refresh(socket)
    put_flash(socket, :error, rejection_message(reason, socket.assigns.minimum_cents))
  end

  defp bid_result(socket, {:error, changeset}), do: assign(socket, form: to_form(changeset))

  defp outcome_flash(socket, :won), do: put_flash(socket, :success, "Hooray you won!")

  defp outcome_flash(socket, :lost),
    do: put_flash(socket, :error, "Uh oh, looks like you lost, better luck next time")

  defp outcome_flash(socket, :none), do: socket

  # Shows the banner for restart_banner_ms; a second restart starts the time
  # over, and the first timer's ref is then stale. The timer goes through
  # LetItBid.Clock, so tests can move time instead of waiting.
  defp show_restart_banner(socket) do
    ref = make_ref()
    Clock.send_after(self(), {:hide_restart_banner, ref}, restart_banner_ms())
    assign(socket, restarted?: true, restart_ref: ref)
  end

  defp restart_banner_ms do
    :let_it_bid
    |> Application.fetch_env!(__MODULE__)
    |> Keyword.fetch!(:restart_banner_ms)
  end

  defp crash_result(socket, {:ok, :crashed}), do: socket

  defp crash_result(socket, {:error, :not_running}),
    do: put_flash(socket, :error, "This auction's server isn't running.")

  defp rejection_message(:too_low, minimum),
    do: "Someone got there first. The minimum is now #{Format.money(minimum)}."

  defp rejection_message(:closed, _minimum), do: "This auction has ended."
  defp rejection_message(:own_auction, _minimum), do: "You can't bid on your own auction."

  defp auction_id(socket), do: socket.assigns.auction.id
end
