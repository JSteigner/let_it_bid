defmodule LetItBidWeb.AuctionLive.New do
  @moduledoc """
  The "sell an item" page: a form for a new auction, validated as the
  seller types. The markup is in `new.html.heex`.
  """

  use LetItBidWeb, :live_view

  alias LetItBid.Auctions

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       duration_options: Auctions.duration_options(),
       condition_options: Auctions.condition_options(),
       form: to_form(Auctions.change_auction_form())
     )}
  end

  @impl true
  def handle_event("validate", %{"auction_form" => params}, socket) do
    form =
      params
      |> Auctions.change_auction_form()
      |> to_form(action: :validate)

    {:noreply, assign(socket, form: form)}
  end

  def handle_event("save", %{"auction_form" => params}, socket) do
    case Auctions.create_auction_from_form(socket.assigns.current_scope, params) do
      {:ok, _auction} ->
        {:noreply,
         socket
         |> put_flash(:info, "Your item is listed.")
         |> push_navigate(to: ~p"/")}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end
end
