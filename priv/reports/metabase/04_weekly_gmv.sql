-- name: Weekly GMV
-- display: bar
SELECT week, gmv_cents / 100.0 AS gmv
FROM reporting.weekly_sales
ORDER BY week
