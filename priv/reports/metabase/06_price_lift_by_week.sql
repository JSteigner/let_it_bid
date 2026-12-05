-- name: Median price lift by week
-- display: line
SELECT week, median_price_lift
FROM reporting.weekly_sales
WHERE median_price_lift IS NOT NULL
ORDER BY week
