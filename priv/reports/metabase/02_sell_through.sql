-- name: Sell-through
-- display: scalar
SELECT round(100.0 * count(*) FILTER (WHERE sold) / nullif(count(*), 0), 1) AS sell_through_percent
FROM reporting.auctions
