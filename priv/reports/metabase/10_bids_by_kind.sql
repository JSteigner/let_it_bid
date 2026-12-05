-- name: Bids by bidder kind
-- display: pie
SELECT kind, sum(bids) AS bids
FROM reporting.bidders
GROUP BY kind
ORDER BY bids DESC
