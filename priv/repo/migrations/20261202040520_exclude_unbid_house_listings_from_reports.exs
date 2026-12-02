defmodule LetItBid.Repo.Migrations.ExcludeUnbidHouseListingsFromReports do
  use Ecto.Migration

  # The demo keeper relists a house auction every few minutes, and almost all
  # of them close untouched: filler, not sales. reporting.auctions (and so
  # weekly_sales and the headline numbers) leaves out live house auctions
  # that closed with no bids. Archive history, real users' auctions and any
  # house auction someone bid on still count.

  @view """
  CREATE OR REPLACE VIEW reporting.auctions AS
  SELECT a.id,
         a.title,
         a.condition,
         a.seller_id,
         s.name AS seller_name,
         s.kind AS seller_kind,
         a.ends_at AS closed_at,
         date_trunc('week', a.ends_at)::date AS week,
         a.starting_price_cents,
         w.amount_cents AS final_price_cents,
         a.winning_bid_id IS NOT NULL AS sold,
         b.bid_count,
         b.bidder_count,
         b.last_minute_bid_count,
         e.extension_count,
         e.server_starts,
         greatest(e.server_starts - 1, 0) AS restarts
  FROM public.auctions a
  JOIN reporting.users s ON s.id = a.seller_id
  LEFT JOIN public.bids w ON w.id = a.winning_bid_id
  CROSS JOIN LATERAL (
    SELECT count(*) AS bid_count,
           count(DISTINCT bidder_id) AS bidder_count,
           count(*) FILTER (WHERE inserted_at >= a.ends_at - interval '60 seconds')
             AS last_minute_bid_count
    FROM public.bids
    WHERE auction_id = a.id
  ) b
  CROSS JOIN LATERAL (
    SELECT count(*) FILTER (WHERE type = 'extended') AS extension_count,
           count(*) FILTER (WHERE type = 'server_started') AS server_starts
    FROM public.auction_events
    WHERE auction_id = a.id
  ) e
  WHERE a.status = 'closed'
  """

  @without_unbid_house_listings """
    AND NOT (
      b.bid_count = 0
      AND a.seller_id IN (SELECT id FROM public.users WHERE email = 'house@letitbid.invalid')
    )
  """

  def change do
    execute @view <> @without_unbid_house_listings, @view
  end
end
