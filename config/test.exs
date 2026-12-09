import Config

# Only in tests, remove the complexity from the password hashing algorithm
config :bcrypt_elixir, :log_rounds, 1

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :let_it_bid, LetItBid.Repo,
  username: System.get_env("DB_USER", "postgres"),
  password: System.get_env("DB_PASSWORD", "postgres"),
  hostname: System.get_env("DB_HOST", "localhost"),
  port: String.to_integer(System.get_env("DB_PORT", "5432")),
  database: "let_it_bid_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :let_it_bid, LetItBidWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "Ff68oiFz8bX9qI0QUHsHlyPARM5NVBT4lg/LYianVBMmINMnBpmDhcgkE0s89xgY",
  server: false

# In test we don't send emails
config :let_it_bid, LetItBid.Mailer, adapter: Swoosh.Adapters.Test

# The test adapter "delivers" mail, so email sign-up and log-in stay on
config :let_it_bid, email_login: true

# LetItBid.Clock asks the test clock, which uses real time unless a test
# freezes it (freeze_clock/0 in AuctionsFixtures)
config :let_it_bid, :clock, LetItBid.FakeClock

# Tests start auction servers themselves; Rehydrator.run/0 is tested directly
config :let_it_bid, start_rehydrator: false

# Auction tests move a frozen clock instead of waiting, so these needn't be
# short for speed. The extension must be longer than window + 300 ms, so
# the "outside the window" test would see a wrong extension move the end
# later (the production values, 10 s each, wouldn't).
config :let_it_bid, LetItBid.Auctions,
  anti_snipe_window_ms: 500,
  anti_snipe_extension_ms: 1_000

# A short restart banner, so the auto-hide test doesn't wait 8 seconds
config :let_it_bid, LetItBidWeb.AuctionLive.Show, restart_banner_ms: 100

# Tests start the demo keeper and house bidders themselves; durations are
# short and fixed-range
config :let_it_bid, start_demo_keeper: false
config :let_it_bid, start_demo_bidders: false

config :let_it_bid, LetItBid.Demo,
  listings: 2,
  duration_ms: 60_000..120_000,
  cleanup_interval_ms: :timer.hours(1),
  max_age_ms: :timer.hours(24)

# Metabase calls go to the Req.Test stub each test sets up
config :let_it_bid, LetItBid.Reports.Metabase,
  req_options: [plug: {Req.Test, LetItBid.Reports.Metabase}]

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# The OS Data page needs os_mon, but its CPU and memory monitors print port
# errors when the test VM exits
config :os_mon, start_cpu_sup: false, start_memsup: false
