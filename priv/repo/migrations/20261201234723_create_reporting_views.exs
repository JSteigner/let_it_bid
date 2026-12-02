defmodule LetItBid.Repo.Migrations.CreateReportingViews do
  use Ecto.Migration

  # The reporting schema holds the one definition of each metric, read by
  # LetItBid.Reports and by Metabase (as a user that can read only this
  # schema). Its views show users by display name and kind, never by email.
  #
  # Timestamps are `timestamp without time zone` holding UTC, so date_trunc
  # gives UTC days and weeks starting Monday. A later change to a view is a
  # new migration with CREATE OR REPLACE VIEW.
  def change do
    execute "CREATE SCHEMA reporting", "DROP SCHEMA reporting"

    execute """
            CREATE VIEW reporting.users AS
            SELECT u.id,
                   CASE
                     WHEN u.email = 'house@letitbid.invalid' THEN 'LetItBid House'
                     WHEN u.email = 'archive@letitbid.invalid' THEN 'LetItBid House (archive)'
                     WHEN u.email IN ('vinyl.vault@letitbid.invalid',
                                      'mint.condition@letitbid.invalid',
                                      'shelf.hunter@letitbid.invalid')
                       THEN split_part(u.email, '@', 1) || ' (bot)'
                     WHEN u.demo THEN 'Demo user'
                     ELSE split_part(u.email, '@', 1)
                   END AS name,
                   CASE
                     WHEN u.email IN ('house@letitbid.invalid', 'archive@letitbid.invalid')
                       THEN 'house'
                     WHEN u.email IN ('vinyl.vault@letitbid.invalid',
                                      'mint.condition@letitbid.invalid',
                                      'shelf.hunter@letitbid.invalid')
                       THEN 'house_bot'
                     WHEN u.demo THEN 'demo'
                     ELSE 'real'
                   END AS kind
            FROM public.users u
            """,
            "DROP VIEW reporting.users"

    execute """
            CREATE VIEW reporting.auctions AS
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
            """,
            "DROP VIEW reporting.auctions"

    execute """
            CREATE VIEW reporting.weekly_sales AS
            SELECT week,
                   count(*) AS closed,
                   count(*) FILTER (WHERE sold) AS sold,
                   round(count(*) FILTER (WHERE sold)::numeric / count(*), 4) AS sell_through,
                   coalesce(sum(final_price_cents), 0)::bigint AS gmv_cents,
                   round(
                     (percentile_cont(0.5) WITHIN GROUP
                        (ORDER BY final_price_cents::numeric / starting_price_cents)
                        FILTER (WHERE sold))::numeric,
                     2
                   ) AS median_price_lift
            FROM reporting.auctions
            GROUP BY week
            """,
            "DROP VIEW reporting.weekly_sales"

    execute """
            CREATE VIEW reporting.bidders AS
            WITH bid_stats AS (
              SELECT b.bidder_id,
                     count(*) AS bids,
                     count(DISTINCT b.auction_id) AS auctions_bid_on
              FROM public.bids b
              JOIN public.auctions a ON a.id = b.auction_id AND a.status = 'closed'
              GROUP BY b.bidder_id
            ), win_stats AS (
              SELECT w.bidder_id, count(*) AS wins, sum(w.amount_cents) AS amount_won_cents
              FROM public.auctions a
              JOIN public.bids w ON w.id = a.winning_bid_id
              WHERE a.status = 'closed'
              GROUP BY w.bidder_id
            )
            SELECT u.id AS bidder_id,
                   u.name,
                   u.kind,
                   s.bids,
                   s.auctions_bid_on,
                   coalesce(ws.wins, 0) AS wins,
                   round(coalesce(ws.wins, 0)::numeric / s.auctions_bid_on, 4) AS win_rate,
                   coalesce(ws.amount_won_cents, 0)::bigint AS amount_won_cents
            FROM bid_stats s
            JOIN reporting.users u ON u.id = s.bidder_id
            LEFT JOIN win_stats ws ON ws.bidder_id = s.bidder_id
            """,
            "DROP VIEW reporting.bidders"

    # Every auction's server starts, open or closed. A restart is any start
    # after the auction's first.
    execute """
            CREATE VIEW reporting.server_starts_daily AS
            SELECT date_trunc('day', inserted_at)::date AS day,
                   count(*) AS starts,
                   count(*) FILTER (WHERE start_number > 1) AS restarts
            FROM (
              SELECT inserted_at,
                     row_number() OVER (PARTITION BY auction_id ORDER BY inserted_at, id)
                       AS start_number
              FROM public.auction_events
              WHERE type = 'server_started'
            ) starts
            GROUP BY 1
            """,
            "DROP VIEW reporting.server_starts_daily"
  end
end
