defmodule LetItBidWeb.Presence do
  @moduledoc """
  Tracks who is watching each auction room, under
  `LetItBid.Auctions.viewers_topic/1`, for the room's viewer count.
  """

  use Phoenix.Presence,
    otp_app: :let_it_bid,
    pubsub_server: LetItBid.PubSub

  alias LetItBid.Auctions

  @doc """
  Subscribes the calling LiveView to an auction room's viewer changes and
  tracks it as one viewer (each open tab counts once).
  """
  @spec track_viewer(integer()) :: :ok
  def track_viewer(auction_id) do
    topic = Auctions.viewers_topic(auction_id)
    :ok = LetItBidWeb.Endpoint.subscribe(topic)
    {:ok, _ref} = track(self(), topic, inspect(self()), %{})
    :ok
  end

  @doc "How many people are watching an auction room."
  @spec viewer_count(integer()) :: non_neg_integer()
  def viewer_count(auction_id) do
    auction_id
    |> Auctions.viewers_topic()
    |> list()
    |> map_size()
  end
end
