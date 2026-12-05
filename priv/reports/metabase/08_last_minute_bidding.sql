-- name: Last-minute bids and extensions by week
-- display: bar
SELECT week, sum(last_minute_bid_count) AS last_minute_bids, sum(extension_count) AS extensions
FROM reporting.auctions
GROUP BY week
ORDER BY week
