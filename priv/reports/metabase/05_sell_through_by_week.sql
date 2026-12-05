-- name: Sell-through by week
-- display: line
SELECT week, round(sell_through * 100, 1) AS sell_through_percent
FROM reporting.weekly_sales
ORDER BY week
