# LetItBid

A live auction house for collectible toys, built with Elixir, Phoenix LiveView, OTP and Metabase reporting.

Every open auction runs as its own supervised process. Bids are applied one at a time, everyone watching sees them instantly, and when an auction process crashes it comes back exactly where it was, because Postgres, not the process, holds the truth. The name is a nod to Erlang's "let it crash" and The Beatles "Let it Be".

> **Status:** live at **[letitbid.fly.dev](https://letitbid.fly.dev)**. Done and tested: the auction engine, a live auction list, a page to sell an item, an auction room where you bid, watch the price move and crash the auction's process, a "try it as a demo user" button, and house auctions with house bidders that keep the demo lively. Every change to an auction is also recorded as an event, and a reporting layer on top of those events (SQL views, a `/reports` page and a Metabase dashboard) turns them into sales, bidding and reliability numbers.

**Stack:** Elixir 1.20 · OTP 29 · Phoenix 1.8 · LiveView 1.2 · Postgres 18

![An auction room: the current bid and high bidder (a house bot), the countdown, 2 people watching, the bid form and the bid history](docs/screenshots/room.png)

## What it shows

- **One GenServer per auction**, started under a `DynamicSupervisor` and found by ID through a `Registry`.
- **Concurrent bids, applied in order.** The server for an auction handles one bid at a time, so 200 simultaneous bids can't both win at the same price.
- **Crash recovery you can try.** Every auction room has a "Crash this auction" button. It kills the auction's process, the supervisor restarts it, and the restarted server reloads its state from Postgres. Everyone in the room sees a banner saying the server restarted, with the same top bid and end time.
- **Restart after a deploy.** At boot, every open auction gets its server back. An auction that ended while the app was down closes right away.
- **Anti-sniping.** A bid in the last 10 seconds pushes the end back, so nobody wins by bidding in the final second.
- **Real-time updates over PubSub.** Servers broadcast only when something changes: a bid, an extension, a close, a restart. Each event goes to the auction's own topic and to an all-auctions topic, so the home page updates every row live without polling.
- **The auction room.** The price, the high bidder, a countdown that runs in the browser, the bid history, and a live count of who's watching (Phoenix Presence). Bids are entered in dollars, prefilled with the minimum, or placed with a one-click "Bid $X" button. When the auction closes, the room shows who won, and the bidders in the room are told whether they won or lost.
- **An event log for reporting.** Every bid, anti-snipe extension, close and server start is written to an `auction_events` table, in the same transaction as the change it records.
- **Reporting from SQL views.** Every number comes from views in a `reporting` schema: on the app's `/reports` page, and on a Metabase dashboard that a mix task sets up through Metabase's API, connected as a read-only user that can see the views and nothing else.
- **A live dashboard.** Phoenix LiveDashboard on the live site, behind a password, with charts of the auction engine (bids, rejections, extensions, closes, server restarts, running servers and viewers) next to the VM, OS and database pages.
- **A demo that looks after itself.** "Try it as a demo user" logs you in with a fresh account, no email needed. A supervised keeper process keeps four house auctions open, relists one whenever it closes, and deletes demo users and old demo auctions after a day. Three house bidders (shown as bots) counter-bid demo users a few seconds after they bid, so the price climbs while you watch.

## Screenshots

**The home page.** Open auctions with their condition, current price and a countdown, all updated live.

![The home page listing four house auctions with condition badges, prices and countdowns](docs/screenshots/home.png)

**After pressing "Crash this auction".** The server was killed and restarted. The price, the high bidder and the end time are unchanged, because they come back from Postgres.

![The auction room with a banner saying the auction server crashed and restarted with the same top bid and end time](docs/screenshots/crash.png)

**When the auction closes.** The winner gets a green flash, and the room shows the result.

![A closed auction: a "Hooray you won!" flash, the winning bid, "Ended", and "Sold for $135.00 to Demo user"](docs/screenshots/closed.png)

## How it works

### Supervision tree

```mermaid
graph TD
    App[LetItBid.Supervisor] --> Repo[Repo]
    App --> PubSub[Phoenix.PubSub]
    App --> Presence[Presence<br/>room viewer counts]
    App --> Registry[Auctions.Registry]
    App --> Sup[Auctions.ServerSupervisor<br/>DynamicSupervisor]
    App --> Rehydrator[Auctions.Rehydrator<br/>runs once at boot]
    App --> Keeper[Demo.Keeper<br/>house listings, cleanup]
    App --> Bidders[Demo.Bidders<br/>house counter-bids]
    App --> Endpoint[Endpoint]
    Sup --> S1[Server: auction 1]
    Sup --> S2[Server: auction 2]
    Sup --> S3[Server: auction N]
```

The order matters. Presence needs `PubSub`, and runs before the `Endpoint` because rooms track their viewers as they mount. Auction servers need `Repo` and `PubSub`. The Rehydrator needs the `Registry` and `ServerSupervisor`, and runs before the `Endpoint`, so open auctions already have servers when the first request arrives. The demo keeper creates house auctions, so it needs the same processes. It counts open auctions in Postgres rather than waiting for the Rehydrator, and starts before the `Endpoint` so the house listings exist before the first visitor. The house bidders place ordinary bids through the auction servers, so they come after them.

### Placing a bid

```mermaid
sequenceDiagram
    participant Web as LiveView
    participant Ctx as Auctions (context)
    participant Srv as Auction server
    participant DB as Postgres
    participant PS as PubSub

    Web->>Ctx: place_bid(scope, auction_id, amount)
    Ctx->>Srv: GenServer.call (starts the server if needed)
    Srv->>Srv: Rules.validate_bid (pure)
    Srv->>DB: insert bid and its event (one transaction)
    Srv->>PS: {:bid_placed, bid}
    Srv->>Srv: Rules.maybe_extend (anti-snipe)
    Srv-->>Ctx: {:ok, bid}
    PS-->>Web: every viewer gets the bid
```

The code is split into three layers:

| Module | Job |
|---|---|
| `LetItBid.Auctions.Rules` | The bidding and anti-snipe rules as pure functions. No processes, no database. |
| `LetItBid.Auctions.Server` | Puts bids in order, runs the close timer, broadcasts changes. It asks `Rules` and saves through the context. |
| `LetItBid.Auctions` | The public API (`create_auction/2`, `place_bid/3`, `fetch_room/1`, reads) and the only place that talks to the database. |

The LiveViews stay thin: the room asks the context for everything it shows (`fetch_room/1`, `bidder_outcome/2`) and only decides how to render it.

## Design decisions

**Postgres is the source of truth.** A bid is saved before the server replies `{:ok, bid}`. The server's in-memory state is a cache that it can always rebuild. That's what makes crash recovery a non-event. ETS would have added a second copy of the state without adding any guarantee.

**The end time is a timestamp, not a countdown.** Each auction stores `ends_at`. On every start or restart the server works out the time left from it and schedules its close timer, so a restart never resets the clock.

**The countdown runs in the browser.** The server broadcasts `ends_at` when it changes, not a message every second. A thousand viewers cost nothing extra while nobody is bidding.

**Anti-sniping resets to "now + 10 seconds".** It doesn't add 10 seconds on top, so overtime stays short and predictable. The end time is never moved earlier. A changed end time is saved, broadcast, and the close timer is rescheduled. Each timer message carries a reference, so a message from a replaced timer is ignored.

**Events are written with the change, not after it.** A bid and its `bid_placed` event go into Postgres in one transaction, and the same goes for extensions and closes. A rejected bid leaves no event, and an event never exists without its change. Server starts are recorded too, so a report can count crashes and restarts, which the auctions table alone can't show.

**Servers are `:transient`.** A crashed server is restarted. One whose auction closed stops normally and stays stopped.

**The restart limit is raised to 50 in 5 seconds.** A supervisor's restart limit is shared by all its children. The default (3 in 5 seconds) would let four unrelated crashes, say during a short database outage, take down every auction at once. 50 still stops a server stuck in a crash loop within seconds. A test kills 20 servers in a row and checks that the supervisor survives.

**A bid that races a stopping server never crashes the caller.** If the server stops or vanishes while a bid is on its way, `place_bid` checks the auction in Postgres. A closed auction returns `{:error, :closed}`. An open one means the server crashed, so the bid goes to the restarted server.

**The room loads once, after the socket connects.** A LiveView renders twice: a plain HTTP render, then again over the websocket. The room skips the first one (it shows only the layout) and fetches, subscribes and counts the viewer once, in the long-lived connected process.

**Money is integer cents.** Never floats. The forms take dollars and convert them to cents with `Decimal`.

**House bidders are ordinary bidders.** Their bids go through the auction server, the rules and the events table like anyone else's. Whether to counter-bid is a pure function (`Demo.counter_bid/3`), checked when the timer fires against the room as it is then. They only bid on auctions sold by the house or a demo user, never a registered user's, only outbid demo users, stop once the price passes three times the starting price, and stay out of an auction's last 5 seconds, so a demo user can still win. They also wait longer as the end nears (2–6 s with over a minute left, 4–10 s with 30 s to a minute, 8–15 s after that), so late counter-bids often land in those last seconds and get skipped.

**Demo data cleans itself up without touching real users.** Once a day has passed, the keeper deletes demo users and old house auctions. A real user's account and auctions are never deleted. When a deleted demo user had bid on someone else's auction, their bids move to a placeholder "former demo user" account, so that auction keeps its bid history and its winner.

**Single node by design.** The `Registry` is local to one node. Running several nodes would mean a distributed registry such as [Horde](https://hex.pm/packages/horde) or [`:syn`](https://hex.pm/packages/syn) plus libcluster, so each auction still has exactly one server across the cluster. That's out of scope for this project.

## Reporting

![The Metabase dashboard: auctions closed, sell-through and GMV tiles, then weekly GMV, sell-through and price-lift charts, last-minute bids and extensions, server restarts per day, bids by bidder kind and a top bidders table](docs/screenshots/metabase.png)

**One source for every number.** A migration creates a `reporting` schema of SQL views over the auctions, bids and `auction_events` tables: `auctions` (one row per closed auction), `weekly_sales`, `bidders`, `server_starts_daily` and `users`. The `/reports` page and the Metabase dashboard both read these views, so they always agree. Reconciliation tests check each view against the raw tables, for example that weekly GMV adds up to the winning bids summed straight from `bids`.

**What the numbers mean:**

- Only closed auctions count. Weeks and days are in UTC, and a week starts on Monday.
- **Sold** means closed with a winning bid. **Sell-through** is sold ÷ closed.
- **GMV** (gross merchandise value) is the sum of the winning bids. **Price lift** is the final price ÷ the starting price, for sold auctions.
- A **last-minute bid** is one placed within 60 seconds of the auction's final end time. **Extensions** count the anti-snipe `extended` events.
- **Restarts** are server starts beyond each auction's first. They count crashes and app reboots alike, since the events can't tell the two apart.
- **Bidder kinds:** `house_bot` for the three house bidders, `demo` for demo users, and `real` for everyone else.
- The views show display names, never email addresses.

**Seeded history.** The demo keeper deletes old house auctions after a day, so on its own the app has little history to report on. `mix reports.seed_history` adds about 90 days of closed auctions, with bids and events, sold by an archive seller that the cleanup never touches. It's seeded, so every run produces the same data, and it does nothing if the history is already there.

**The Metabase dashboard.** Each chart is a SQL file in `priv/reports/metabase/`: a name, a display type and a query over the views. A test runs every one of them as the read-only user, so a chart can't use a column or table that user can't see. `mix reports.setup_metabase` runs Metabase's first-time setup, connects it to Postgres as that user (checking the connection first), creates or updates one card per file, and lays them out on a "LetItBid" dashboard. Everything is found by name, so running it again updates the dashboard instead of duplicating it. Its tests run against a fake Metabase built on `Req.Test`.

Metabase keeps its own settings, account and dashboards in a small database file inside its Docker volume. The data it charts comes from the app's Postgres, through the read-only user.

To run it locally, with the app's Postgres already running:

```bash
mix reports.seed_history
```

```bash
docker compose up -d metabase
```

Set `REPORTS_READER_PASSWORD` (the read-only user's password), plus `METABASE_ADMIN_EMAIL` and `METABASE_ADMIN_PASSWORD` (the Metabase admin account the task creates), then:

```bash
mix reports.create_reader
```

```bash
mix reports.setup_metabase
```

The last command prints the dashboard's address, usually [localhost:3000/dashboard/2](http://localhost:3000/dashboard/2) (a fresh Metabase install ships with a sample dashboard as number 1). Passwords come only from environment variables, never the command line, and nothing logs Metabase's request or response bodies, because they carry passwords.

The read-only user can read the views and nothing in the `public` schema. If your Postgres trusts local connections (Postgres.app does by default), it won't check that user's password, but the user's permissions still apply.

## Live dashboard

Phoenix LiveDashboard runs at `/admin/dashboard`, both locally and on the live site.

![LiveDashboard's Metrics page with the auction charts: bids placed and their amounts, auctions closed by sold, auction server starts, and the running servers and viewers](docs/screenshots/dashboard.png)

**What's on it:**

- **Auction metrics**, on the Metrics page under `let_it_bid`:
  - bids placed and their amounts;
  - rejected bids, by reason;
  - anti-snipe extensions;
  - auctions closed, sold or not;
  - auction server starts (at creation, at boot and after a crash);
  - running auction servers and people watching.

  The `Auctions` context emits a telemetry event for each change, so the auction server stays a coordinator. The running counts are polled every 10 seconds from memory (the `Registry` and Presence), never from Postgres, so the dashboard doesn't keep the database awake.
- **Metrics history.** `LetItBidWeb.MetricsHistory` keeps the last 100 points of each metric in memory, so a chart opens with recent data instead of empty. Its telemetry handlers cast each point to it, so a bid or a query never waits on the history. It starts over when the app restarts.
- **OS Data** (`os_mon`): the machine's CPU, memory and disk.
- **Ecto Stats** (`ecto_psql_extras`): table and index sizes, cache hit rates, bloat, locks and connections. It queries Postgres only while the page is open. The query-stats views (slowest and most-called queries) need the `pg_stat_statements` extension, which Fly Managed Postgres doesn't offer, so they show as unavailable there.
- LiveDashboard's built-in pages: processes, ETS tables, ports, sockets and each application's supervision tree.

**Access.** The dashboard is behind HTTP basic auth (`LetItBidWeb.DashboardAuth`). On Fly, set the credentials as secrets (this restarts the app):

```bash
fly secrets set DASHBOARD_USERNAME=<username> DASHBOARD_PASSWORD=<password>
```

Until both are set, the dashboard is locked and every request gets a 401, so a deploy missing them never exposes it. In dev it's open, with no password (`dashboard_auth: false` in `config/dev.exs`).

## Testing

The project is built test-first. Highlights from the suite:

- **Concurrency:** 200 bids from 10 bidders at once. Saved amounts must strictly increase in the order they were accepted, and the database must match the server's state.
- **Crash recovery:** kill a server with `Process.exit(pid, :kill)`. The restarted server keeps the top bid, rejects a lower bid, and still closes on time with the right winner.
- **Race conditions:** a stale timer message is ignored, a bid arriving as the server closes gets `{:error, :closed}`, and a bid sent right after a crash reaches the restarted server.
- **Rehydration:** open auctions get servers at boot, and overdue ones close immediately.
- **The auction room:** a bid shows up for everyone in the room, an extension moves the countdown, the viewer count follows people joining and leaving, the crash button brings up the restart banner with the same price, and at the close the winner, the other bidders and a watcher who never bid each see the right thing.
- **Live pages:** the home page updates a row when a bid or extension arrives, and adds or drops auctions as they open and close.
- **Events:** each change writes its event, and a rejected bid writes none.
- **House bidders:** they outbid a demo user with the minimum, leave real users alone, stop at the price cap, and stay out of the last 5 seconds.
- **Demo cleanup:** real users are never touched, a demo user's winning bid survives their deletion, and an overdue auction that's still open is never deleted.
- **No `Process.sleep`:** tests wait on monitors, `assert_receive` and `:sys.get_state/1`.
- **No waiting for timers:** the auction server and context get the time and their close timers from `LetItBid.Clock`. Tests that need time to pass freeze a test clock and move it forward (`freeze_clock/0`, `advance_clock/1`), and every timer that comes due fires at once. An auction "ending in 800 ms" closes the moment the test says so, with no real wait and no timing margin to flake on. The test clock uses real time unless a test freezes it, so other tests don't notice it.

**Every test has been shown to fail.** I checked the suite with hand-written mutation testing: about 250 deliberate bugs so far (flipped comparisons, dropped broadcasts, a missing rescheduled timer, a lowered restart limit, a cleanup that deletes everyone, bots that ignore the price cap), each run against its tests. Every one was caught, and every test written for the project (the generated auth tests aside) failed under at least one bug. Along the way, about ten tests turned out to pass even with a real bug in place, and were strengthened until they didn't.

**The whole suite runs in under 3 seconds.** The slow part was the sync tests: the ones that start auction servers run one at a time, so every wait adds up. They went from 9.5 seconds to 1.2 in two steps:

| Step | Sync tests | What changed |
|---|---|---|
| Before | 9.5 s | Tests waited out real timers: auctions ending in under a second, house-bidder delays, the restart banner. |
| Shorter waits | 7.5 s | The house-bidder tests trace the bidder process and continue as soon as it handles its timer message, instead of waiting a fixed time. The test config shortens the anti-snipe extension (1 s → 0.9 s) and the restart banner (0.5 s → 0.1 s). |
| Controllable clock | **1.2 s** | Auction tests freeze the clock and move it forward (see "No waiting for timers" above), so an auction closes the moment the test says so. |

The async tests take about 1.1 s throughout. With the clock, the whole run went from 8.9 seconds to 2.3 (491 tests, measured locally). The speed has one side effect: `ServerSupervisor` allows 50 restarts in 5 seconds, and the crash tests restart about 28 servers. A single run stays under the limit, but `mix test --repeat-until-failure` repeats in the same VM fast enough to go over it. Check stability with separate `mix test` runs instead.

`mix precommit` runs the whole quality gate: compile with warnings as errors, an `xref` check that no module has a compile-time dependency on a module with dependencies of its own, a check for unused entries in `mix.lock`, `hex.audit`, format, `credo --strict`, Dialyzer, and tests with a 95% coverage minimum (currently 97.8%).

## Running it locally

You need Elixir 1.20 / OTP 29 (see `.tool-versions`) and Postgres 18 on port 5432. If you don't have Postgres installed:

```bash
docker compose up -d
```

Then:

```bash
mix setup
```

```bash
iex -S mix phx.server
```

The app runs at [localhost:4000](http://localhost:4000), with four house auctions already open. Click "Try it as a demo user", open an auction, and bid: a house bidder will usually answer within a few seconds. Open the same auction in a second tab to watch the viewer count and the bids update in both, or press "Crash this auction" to see it recover. "Sell an item" lists your own. To connect to a different Postgres, set `DB_HOST`, `DB_PORT`, `DB_USER` and `DB_PASSWORD`.

Everything the pages do is also available from `iex`, through the `Auctions` context:

```elixir
alias LetItBid.{Accounts, Auctions}
alias LetItBid.Accounts.Scope

{:ok, seller} = Accounts.register_user(%{email: "seller@example.com"})
{:ok, bidder} = Accounts.register_user(%{email: "bidder@example.com"})

{:ok, auction} =
  Auctions.create_auction(Scope.for_user(seller), %{
    title: "Vintage robot",
    condition: :loose,
    starting_price_cents: 1_000,
    min_increment_cents: 100,
    ends_at: DateTime.add(DateTime.utc_now(), 1, :hour)
  })

Auctions.place_bid(Scope.for_user(bidder), auction.id, 1_500)
#=> {:ok, %LetItBid.Auctions.Bid{amount_cents: 1500, ...}}

# Crash it and watch it come back with the same state
Auctions.crash_server(Scope.for_user(bidder), auction.id)
Auctions.place_bid(Scope.for_user(bidder), auction.id, 1_550)
#=> {:error, :too_low}

auction.id
|> Auctions.list_events()
|> Enum.map(& &1.type)
#=> [:server_started, :bid_placed, :server_started]
```

## Deploying

The live site runs on [Fly.io](https://fly.io) for about $4 a month: one small app machine and Fly Managed Postgres on the Developer plan, both in Ashburn, Virginia (`iad`).

**It runs only while someone's there.** The app scales to zero: Fly stops the machine a few minutes after its last connection and starts it again on the next request. That first request takes about 4 seconds instead of 0.2 (the VM boots in under a second; the app is serving about 3 seconds later), and longer after a long quiet spell, when Fly has paused the database too. Three things keep that true:

- An open LiveView socket counts as activity, so a tab that's been hidden for 5 minutes drops its socket, and reconnects when it's shown again (`assets/js/disconnect_when_hidden.js`).
- The house bidders only act in answer to a person's bid, and the keeper's other timers don't keep a stopped machine running.
- The keeper cleans up demo data when it starts, not only every hour, since a machine that scales to zero may never stay up that long.

**Demo login only.** Production has no mail provider, so email sign-up and log-in are off (`config :let_it_bid, email_login: false`). Visitors get in with "Try it as a demo user".

**Off switches.** `START_DEMO_KEEPER=false` or `START_DEMO_BIDDERS=false` stops the house keeper or bidders (`fly secrets set ...` restarts the app; `fly secrets unset ...` turns them back on).

**Deploys.** Every push to `main` deploys once CI passes (`.github/workflows/fly-deploy.yml`), using a deploy token for this app only that expires in December 2027. Each deploy runs migrations first (`release_command`), so a failing migration stops the deploy before the new version goes live. A paused database can take a while to wake, so the migrate step retries for about 90 seconds before giving up (`LetItBid.Release.with_db_retries/2`).

**One machine, on purpose.** `fly launch` and `fly deploy` add a second machine for high availability by default. The `Registry` is node-local, so two machines would each run a server for the same auction. Keep it at one (`fly scale count 1`).

Setting it up from scratch:

```bash
fly launch --no-deploy --copy-config --no-db
fly mpg create            # Developer plan, region iad
fly mpg attach <cluster-id> -a letitbid
fly deploy
fly scale count 1
fly ssh console -C "/app/bin/let_it_bid eval 'LetItBid.Release.seed_history()'"
```

**Rolling back.** Redeploy the previous image first (`fly releases --image`, then `fly deploy --image <ref>`), then roll the migration back if it must be undone: `fly ssh console -C "/app/bin/let_it_bid eval 'LetItBid.Release.rollback(LetItBid.Repo, <version>)'"`. In the other order, the next deploy would run the migration again.

**Renewing the deploy token** (before December 2027):

```bash
fly tokens create deploy -a letitbid --expiry 8760h --name github-actions | gh secret set FLY_API_TOKEN
```

Then revoke the old one with `fly tokens list -a letitbid` and `fly tokens revoke <id>`.

## Checks

```bash
mix test
```

```bash
mix precommit
```

```bash
mix docs
```
