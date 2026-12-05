-- name: Server restarts per day
-- display: bar
SELECT day, restarts
FROM reporting.server_starts_daily
ORDER BY day
