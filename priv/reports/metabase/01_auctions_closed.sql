-- name: Auctions closed
-- display: scalar
SELECT count(*) AS auctions_closed
FROM reporting.auctions
