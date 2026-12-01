defmodule LetItBidWeb.AuctionComponents do
  @moduledoc """
  Components for showing auctions: a list row, the auction room's details,
  bid history rows, a closed auction's result, and a live countdown.
  """

  use Phoenix.Component
  use LetItBidWeb, :verified_routes

  alias Phoenix.LiveView.Rendered

  alias LetItBid.Auctions.{Auction, Bid}
  alias LetItBidWeb.Format

  @house_email LetItBid.Demo.house_email()
  @house_bidder_emails LetItBid.Demo.house_bidder_emails()
  @condition_labels Map.new(LetItBid.Auctions.condition_options(), fn {label, value} ->
                      {value, label}
                    end)

  @doc """
  One auction in a list: title, seller, current (or starting) price, and a
  countdown to its end. Expects an auction from `Auctions.list_open_auctions/0`
  or `Auctions.fetch_auction/1`, with the seller and `top_bid_cents` loaded.
  """
  @spec auction_row(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :auction, Auction, required: true

  def auction_row(assigns) do
    ~H"""
    <div id={@id} class="flex items-center justify-between gap-4 py-4">
      <div class="min-w-0">
        <.link
          navigate={~p"/auctions/#{@auction.id}"}
          class="block truncate font-semibold hover:underline"
        >
          {@auction.title}
        </.link>
        <p class="text-sm text-base-content/60">by {user_name(@auction.seller)}</p>
        <p
          :if={@auction.condition}
          id={"#{@id}-condition"}
          class="mt-1 inline-block rounded-full border border-base-300 px-2 py-0.5 text-xs text-base-content/70"
        >
          {condition_label(@auction.condition)}
        </p>
      </div>
      <div class="shrink-0 text-right">
        <p class="font-semibold tabular-nums">{Format.money(current_price(@auction))}</p>
        <p class="text-xs text-base-content/60">{price_label(@auction)}</p>
        <.countdown id={"#{@id}-countdown"} ends_at={@auction.ends_at} class="text-sm" />
      </div>
    </div>
    """
  end

  @doc """
  The auction room's details: title, condition, seller, current price, the
  high bidder and the countdown. Expects an auction from
  `Auctions.fetch_auction/1` and the top bid with its bidder (or `nil`).
  """
  @spec auction_details(map()) :: Rendered.t()
  attr :auction, Auction, required: true
  attr :top_bid, Bid, default: nil

  def auction_details(assigns) do
    ~H"""
    <div class="space-y-3">
      <h1 id="auction-title" class="text-2xl font-bold tracking-tight">{@auction.title}</h1>
      <div class="flex flex-wrap items-center gap-2 text-sm text-base-content/70">
        <span id="auction-seller">by {user_name(@auction.seller)}</span>
        <span
          :if={@auction.condition}
          id="auction-condition"
          class="rounded-full border border-base-300 px-2 py-0.5 text-xs"
        >
          {condition_label(@auction.condition)}
        </span>
      </div>
      <p :if={@auction.description} class="text-base-content/80">{@auction.description}</p>
      <div class="flex items-end justify-between gap-4 rounded-box bg-base-200 p-4">
        <div>
          <p id="auction-price" class="text-3xl font-bold tabular-nums">
            {Format.money(current_price(@auction))}
          </p>
          <p class="text-sm text-base-content/60">{price_label(@auction)}</p>
          <p :if={@top_bid} id="auction-high-bidder" class="mt-1 text-sm font-medium">
            {high_bidder_label(@auction)}: {user_name(@top_bid.bidder)}
          </p>
        </div>
        <.clock auction={@auction} />
      </div>
    </div>
    """
  end

  @doc """
  One bid in an auction's history: who bid and how much. Expects a bid from
  `Auctions.bid_history/1`, with its bidder loaded.
  """
  @spec bid_row(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :bid, Bid, required: true

  def bid_row(assigns) do
    ~H"""
    <li id={@id} class="flex items-center justify-between py-2 text-sm">
      <span>{user_name(@bid.bidder)}</span>
      <span class="font-semibold tabular-nums">{Format.money(@bid.amount_cents)}</span>
    </li>
    """
  end

  @doc """
  A closed auction's result: the winning bid and its bidder, or that nobody
  bid. `top_bid` is the highest bid, with its bidder loaded, or `nil`.
  """
  @spec auction_result(map()) :: Rendered.t()
  attr :top_bid, Bid, default: nil

  def auction_result(%{top_bid: nil} = assigns) do
    ~H"""
    <p id="auction-result" class="text-lg font-semibold">Ended with no bids</p>
    """
  end

  def auction_result(assigns) do
    ~H"""
    <p id="auction-result" class="text-lg font-semibold">
      Sold for {Format.money(@top_bid.amount_cents)} to {user_name(@top_bid.bidder)}
    </p>
    """
  end

  @doc """
  Counts down to `ends_at` in the browser through the `Countdown` hook
  (`assets/js/hooks/countdown.js`), with no server ticks. When the server
  sends a new `ends_at` (an anti-snipe extension), the countdown follows it.
  """
  @spec countdown(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :ends_at, DateTime, required: true
  attr :class, :any, default: nil

  def countdown(assigns) do
    ~H"""
    <p
      id={@id}
      class={["tabular-nums", @class]}
      phx-hook="Countdown"
      phx-update="ignore"
      data-ends-at={DateTime.to_iso8601(@ends_at)}
    >
    </p>
    """
  end

  # The room's countdown while the auction is open; "Ended" once it closes.
  defp clock(%{auction: %{status: :closed}} = assigns) do
    ~H"""
    <p id="auction-ended" class="text-lg font-semibold">Ended</p>
    """
  end

  defp clock(assigns) do
    ~H"""
    <.countdown id="auction-countdown" ends_at={@auction.ends_at} class="text-lg font-semibold" />
    """
  end

  defp current_price(%{top_bid_cents: nil, starting_price_cents: starting_price}),
    do: starting_price

  defp current_price(%{top_bid_cents: top_bid}), do: top_bid

  defp condition_label(condition), do: Map.fetch!(@condition_labels, condition)

  defp price_label(%{top_bid_cents: nil}), do: "starting price"
  defp price_label(%{status: :closed}), do: "winning bid"
  defp price_label(_auction), do: "current bid"

  defp high_bidder_label(%{status: :closed}), do: "Winner"
  defp high_bidder_label(_auction), do: "High bidder"

  defp user_name(%{email: @house_email}), do: "LetItBid House"

  defp user_name(%{email: email}) when email in @house_bidder_emails,
    do: "#{local_part(email)} (bot)"

  defp user_name(%{demo: true}), do: "Demo user"
  defp user_name(%{email: email}), do: local_part(email)

  defp local_part(email) do
    email
    |> String.split("@")
    |> hd()
  end
end
