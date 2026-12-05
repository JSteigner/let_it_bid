-- name: GMV
-- display: scalar
SELECT coalesce(sum(final_price_cents) FILTER (WHERE sold), 0) / 100.0 AS gmv
FROM reporting.auctions
