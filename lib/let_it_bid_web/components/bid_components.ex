defmodule LetItBidWeb.BidComponents do
  @moduledoc """
  The auction room's bid panel. Separate from `LetItBidWeb.AuctionComponents`
  because it needs the form and demo components, which `use LetItBidWeb, :html`
  brings in (and that imports `AuctionComponents` itself).
  """

  use LetItBidWeb, :html

  alias Phoenix.LiveView.Rendered

  alias LetItBid.Accounts.Scope
  alias LetItBid.Auctions.{Auction, Bid}

  @doc """
  The panel under the price, one clause per case: a closed auction's result,
  a prompt to log in, a note for the seller, or the bid form with a one-click
  minimum bid and the crash button.
  """
  @spec bid_panel(map()) :: Rendered.t()
  attr :auction, Auction, required: true
  attr :current_scope, Scope, default: nil
  attr :form, Phoenix.HTML.Form, required: true
  attr :minimum_cents, :integer, required: true
  attr :top_bid, Bid, default: nil

  def bid_panel(%{auction: %{status: :closed}} = assigns) do
    ~H"""
    <div id="bid-panel" class="rounded-box border border-base-300 p-4">
      <.auction_result top_bid={@top_bid} />
    </div>
    """
  end

  def bid_panel(%{current_scope: nil} = assigns) do
    ~H"""
    <div id="bid-panel" class="space-y-3 rounded-box border border-base-300 p-4">
      <p>
        <.link navigate={~p"/users/log-in"} class="font-semibold underline">Log in</.link>
        or try it as a demo user to bid.
      </p>
      <.demo_login_button />
    </div>
    """
  end

  def bid_panel(%{current_scope: %{user: %{id: id}}, auction: %{seller_id: id}} = assigns) do
    ~H"""
    <div id="bid-panel" class="rounded-box border border-base-300 p-4">
      <p>This is your auction. Watch the bids come in.</p>
    </div>
    """
  end

  def bid_panel(assigns) do
    ~H"""
    <div id="bid-panel" class="space-y-3 rounded-box border border-base-300 p-4">
      <.form for={@form} id="bid-form" phx-change="validate" phx-submit="bid">
        <label for={@form[:amount].id} class="label">Your bid ($)</label>
        <%!-- Top-aligned, so an error under the input doesn't move the button;
             pt-1 matches the input's fieldset padding --%>
        <div class="flex items-start gap-2">
          <div class="flex-1">
            <.input
              field={@form[:amount]}
              type="number"
              min="0.01"
              step="0.01"
              phx-debounce="300"
            />
          </div>
          <div class="pt-1">
            <.button id="bid-submit" variant="primary" phx-disable-with="Bidding…">Bid</.button>
          </div>
        </div>
      </.form>
      <div class="flex flex-wrap gap-2">
        <.button id="bid-minimum-button" phx-click="bid_minimum" phx-disable-with="Bidding…">
          Bid {LetItBidWeb.Format.money(@minimum_cents)}
        </.button>
        <.button
          id="crash-button"
          phx-click="crash"
          data-confirm="Kill this auction's server process? It will restart with the same state."
        >
          Crash this auction
        </.button>
      </div>
    </div>
    """
  end
end
