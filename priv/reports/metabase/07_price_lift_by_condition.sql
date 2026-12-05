-- name: Price lift by condition
-- display: bar
SELECT
  condition,
  round((percentile_cont(0.5) WITHIN GROUP (ORDER BY final_price_cents::numeric / starting_price_cents))::numeric, 2) AS median_price_lift,
  count(*) AS sold
FROM reporting.auctions
WHERE sold AND condition IS NOT NULL
GROUP BY condition
ORDER BY median_price_lift DESC
