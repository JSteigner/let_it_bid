# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :let_it_bid, :scopes,
  user: [
    default: true,
    module: LetItBid.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:user, :id],
    schema_key: :user_id,
    schema_type: :id,
    schema_table: :users,
    test_data_fixture: LetItBid.AccountsFixtures,
    test_setup_helper: :register_and_log_in_user
  ]

config :let_it_bid,
  ecto_repos: [LetItBid.Repo],
  generators: [timestamp_type: :utc_datetime]

# Anti-sniping: a bid in the last `window` pushes the end to now + `extension`.
config :let_it_bid, LetItBid.Auctions,
  anti_snipe_window_ms: 10_000,
  anti_snipe_extension_ms: 10_000

# House auctions kept open by LetItBid.Demo.Keeper, demo cleanup, and the
# house bidders (LetItBid.Demo.Bidders) that counter-bid demo users up to
# max_price_multiple times the starting price. bidder_delay_ms is how long a
# bidder waits, by time left: {more than this many ms left, wait range}.
# Longer waits near the end make it easier for demo users to win.
config :let_it_bid, LetItBid.Demo,
  listings: 4,
  duration_ms: 180_000..600_000,
  cleanup_interval_ms: :timer.hours(1),
  max_age_ms: :timer.hours(24),
  bidder_delay_ms: [
    {60_000, 2_000..6_000},
    {30_000, 4_000..10_000},
    {0, 8_000..15_000}
  ],
  max_price_multiple: 3

# How long the auction room shows the "server restarted" banner.
config :let_it_bid, LetItBidWeb.AuctionLive.Show, restart_banner_ms: 8_000

# Configure the endpoint
config :let_it_bid, LetItBidWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: LetItBidWeb.ErrorHTML, json: LetItBidWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: LetItBid.PubSub,
  live_view: [signing_salt: "DOax+tWG"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :let_it_bid, LetItBid.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  let_it_bid: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  let_it_bid: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
