-- name: Top bidders
-- display: table
SELECT
  name,
  kind,
  wins,
  round(win_rate * 100, 1) AS win_rate_percent,
  amount_won_cents / 100.0 AS amount_won,
  bids
FROM reporting.bidders
ORDER BY wins DESC, amount_won_cents DESC
LIMIT 10
