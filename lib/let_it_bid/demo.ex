defmodule LetItBid.Demo do
  @moduledoc """
  Keeps the demo usable: house auctions that are always open, and cleanup
  of demo users and old demo auctions.

  `LetItBid.Demo.Keeper` calls these on a schedule. Real users' accounts and
  auctions are never deleted. Their bids on house auctions go when those
  auctions are cleaned up, since demo auctions are throwaway.
  """

  import Ecto.Query

  alias LetItBid.Accounts.{Scope, User}
  alias LetItBid.Auctions
  alias LetItBid.Auctions.{Auction, Bid}
  alias LetItBid.{Clock, Repo}

  @house_email "house@letitbid.invalid"
  @former_demo_email "former-demo@letitbid.invalid"

  @house_bidder_emails ~w[
    vinyl.vault@letitbid.invalid
    mint.condition@letitbid.invalid
    shelf.hunter@letitbid.invalid
  ]

  # House bidders stay out of an auction's last 5 seconds, so a demo user who
  # bids at the very end can win.
  @bidders_quiet_ms 5_000

  # Read at compile time: a bad file fails the build, and editing it
  # recompiles this module. Keys become atoms from this trusted file only.
  @catalog_path Path.expand("../../priv/demo/catalog.json", __DIR__)
  @external_resource @catalog_path
  @catalog @catalog_path
           |> File.read!()
           |> Jason.decode!(keys: :atoms)

  @doc """
  The house account's email, for showing it by name instead of as a user.
  """
  @spec house_email() :: String.t()
  def house_email, do: @house_email

  @doc """
  The account that sells the house auctions. Created on first use.
  """
  @spec house_seller!() :: User.t()
  def house_seller!, do: get_or_create_user!(@house_email, false)

  @doc """
  The placeholder that takes over a deleted demo user's bids on other
  people's auctions, so those auctions keep their bid history and winner.
  Created on first use, and never cleaned up.
  """
  @spec former_demo_user!() :: User.t()
  def former_demo_user!, do: get_or_create_user!(@former_demo_email, true)

  @doc """
  The toys house auctions are listed from (`priv/demo/catalog.json`): each
  with a title, description, condition and prices, as auction attributes.
  """
  @spec catalog() :: [map()]
  def catalog, do: @catalog

  @doc """
  The house bidders that counter-bid demo users on house auctions (see
  `LetItBid.Demo.Bidders`). Confirmed, non-demo accounts, so cleanup keeps
  them. Created on first use.
  """
  @spec house_bidders!() :: [User.t()]
  def house_bidders!, do: Enum.map(@house_bidder_emails, &get_or_create_user!(&1, false))

  @doc """
  The house bidders' emails, for marking them as bots where names are shown.
  """
  @spec house_bidder_emails() :: [String.t()]
  def house_bidder_emails, do: @house_bidder_emails

  @doc """
  The name shown for a user wherever names appear (bid history, the high
  bidder, the header), never their email:

    * the house seller is "LetItBid House"
    * house bidders are their email's local part, marked "(bot)"
    * demo users are their fun name, marked "(demo)"
    * the placeholder for deleted demo users is "Former demo user"
    * demo users created before fun names existed are "Demo user"
    * everyone else is their email's local part
  """
  @spec display_name(User.t()) :: String.t()
  def display_name(%User{email: @house_email}), do: "LetItBid House"
  def display_name(%User{email: @former_demo_email}), do: "Former demo user"

  def display_name(%User{email: email}) when email in @house_bidder_emails,
    do: "#{local_part(email)} (bot)"

  def display_name(%User{demo: true, demo_name: nil}), do: "Demo user"
  def display_name(%User{demo: true, demo_name: name}), do: "#{name} (demo)"
  def display_name(%User{email: email}), do: local_part(email)

  @doc """
  Decides whether a house bidder should outbid the room's top bidder at `now`.

  Returns `{:bid, minimum_cents}` when the auction is sold by the house or
  by a demo user (never a registered user, whose prices bots mustn't push
  up), still open with at least 5 seconds left, its top bid is a demo
  user's, and the minimum next bid is at most `max_price_multiple` times the
  starting price; otherwise `:skip`. The cap and the quiet last seconds let a
  demo user win.
  """
  @spec counter_bid(Auctions.room(), pos_integer(), DateTime.t()) :: {:bid, pos_integer()} | :skip
  def counter_bid(
        %{
          auction: %Auction{
            status: :open,
            seller: %User{email: seller_email, demo: demo_seller?},
            starting_price_cents: starting_price_cents,
            ends_at: ends_at
          },
          top_bid: %Bid{bidder: %User{demo: true}},
          minimum_cents: minimum_cents
        },
        max_price_multiple,
        now
      )
      when (seller_email == @house_email or demo_seller? == true) and
             minimum_cents <= starting_price_cents * max_price_multiple do
    if DateTime.diff(ends_at, now, :millisecond) >= @bidders_quiet_ms,
      do: {:bid, minimum_cents},
      else: :skip
  end

  def counter_bid(_room, _max_price_multiple, _now), do: :skip

  @doc """
  How long a house bidder waits before deciding to counter-bid, given the
  auction's `ends_at` and `now`: the delay range of the first tier whose
  threshold the time left is over. `tiers` is
  `config :let_it_bid, LetItBid.Demo, bidder_delay_ms:`, a list of
  `{threshold_ms, delay_range_ms}` from the most time left to the least,
  ending with a `0` threshold. Past the end, the last tier applies.

  Waits grow as the end nears, so more counter-bids land in the quiet last
  seconds (see `counter_bid/3`) and are skipped, which lets a demo user win.
  """
  @spec counter_bid_delay([{non_neg_integer(), Range.t()}], DateTime.t(), DateTime.t()) ::
          Range.t()
  def counter_bid_delay(tiers, ends_at, now) do
    time_left_ms = DateTime.diff(ends_at, now, :millisecond)
    {_threshold_ms, last_range} = List.last(tiers)

    Enum.find_value(tiers, last_range, fn {threshold_ms, range} ->
      if time_left_ms > threshold_ms, do: range
    end)
  end

  @doc """
  Creates house auctions until `target` are open. Returns the new ones.
  """
  @spec ensure_listings(pos_integer()) :: {:ok, [Auction.t()]}
  def ensure_listings(target) do
    house = house_seller!()
    open_titles = open_titles(house.id)

    created =
      @catalog
      |> Enum.reject(&(&1.title in open_titles))
      |> Enum.take_random(max(target - length(open_titles), 0))
      |> Enum.map(&create_listing!(house, &1))

    {:ok, created}
  end

  @doc """
  Deletes, in one transaction:

    * closed house auctions that ended before `cutoff`, with their bids;
    * demo users created before `cutoff` who have no open auction. Their
      closed auctions go with them, and their bids on other auctions move
      to `former_demo_user!/0`.

  Returns how many auctions and users were deleted.
  """
  @spec delete_expired(DateTime.t()) ::
          {:ok, %{auctions: non_neg_integer(), users: non_neg_integer()}}
  def delete_expired(cutoff) do
    Repo.transact(fn ->
      former_id = former_demo_user!().id
      expiring_ids = expiring_demo_user_ids(cutoff)

      {house_auctions, _} =
        Auction
        |> where(status: :closed)
        |> where([a], a.ends_at < ^cutoff)
        |> where([a], a.seller_id in subquery(user_ids_by_email(@house_email)))
        |> Repo.delete_all()

      {demo_auctions, _} =
        Auction
        |> where(status: :closed)
        |> where([a], a.seller_id in ^expiring_ids)
        |> Repo.delete_all()

      {_moved, _} =
        Bid
        |> where([b], b.bidder_id in ^expiring_ids)
        |> Repo.update_all(set: [bidder_id: former_id])

      {users, _} =
        User
        |> where([u], u.id in ^expiring_ids)
        |> Repo.delete_all()

      {:ok, %{auctions: house_auctions + demo_auctions, users: users}}
    end)
  end

  defp open_titles(seller_id) do
    Auction
    |> where(status: :open, seller_id: ^seller_id)
    |> select([a], a.title)
    |> Repo.all()
  end

  defp create_listing!(house, item) do
    ends_at = DateTime.add(Clock.now(), random_duration_ms(), :millisecond)
    attrs = Map.put(item, :ends_at, ends_at)

    {:ok, auction} =
      house
      |> Scope.for_user()
      |> Auctions.create_auction(attrs)

    auction
  end

  defp random_duration_ms do
    :let_it_bid
    |> Application.fetch_env!(__MODULE__)
    |> Keyword.fetch!(:duration_ms)
    |> Enum.random()
  end

  # Demo users created before the cutoff with no open auction of their own,
  # leaving out the placeholder that takes over their bids.
  defp expiring_demo_user_ids(cutoff) do
    open_auctions =
      Auction
      |> where(status: :open)
      |> where([a], a.seller_id == parent_as(:user).id)

    query =
      from u in User,
        as: :user,
        where: u.demo,
        where: u.email != @former_demo_email and u.inserted_at < ^cutoff,
        where: not exists(open_auctions),
        select: u.id

    Repo.all(query)
  end

  defp user_ids_by_email(email) do
    User
    |> where(email: ^email)
    |> select([u], u.id)
  end

  defp get_or_create_user!(email, demo?) do
    Repo.get_by(User, email: email) || insert_confirmed_user!(email, demo?)
  end

  defp insert_confirmed_user!(email, demo?) do
    %User{demo: demo?, confirmed_at: DateTime.utc_now(:second)}
    |> User.email_changeset(%{email: email})
    |> Repo.insert!()
  end

  defp local_part(email) do
    email
    |> String.split("@")
    |> hd()
  end
end
