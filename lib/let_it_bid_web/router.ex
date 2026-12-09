defmodule LetItBidWeb.Router do
  @moduledoc """
  Routes, pipelines and the authentication `live_session`s.
  """

  use LetItBidWeb, :router

  import LetItBidWeb.UserAuth
  import Phoenix.LiveDashboard.Router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {LetItBidWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
  end

  # Basic auth in production; see LetItBidWeb.DashboardAuth.
  pipeline :dashboard do
    plug LetItBidWeb.DashboardAuth
  end

  scope "/admin" do
    pipe_through [:browser, :dashboard]

    live_dashboard "/dashboard",
      metrics: LetItBidWeb.Telemetry,
      metrics_history: {LetItBidWeb.MetricsHistory, :data, []},
      ecto_repos: [LetItBid.Repo]
  end

  # Swoosh mailbox preview in development
  if Application.compile_env(:let_it_bid, :dev_routes) do
    scope "/dev" do
      pipe_through :browser

      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  ## Authentication routes

  scope "/", LetItBidWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [{LetItBidWeb.UserAuth, :require_authenticated}] do
      live "/users/settings", UserLive.Settings, :edit
      live "/users/settings/confirm-email/:token", UserLive.Settings, :confirm_email
      live "/auctions/new", AuctionLive.New, :new
    end

    post "/users/update-password", UserSessionController, :update_password
  end

  scope "/", LetItBidWeb do
    pipe_through [:browser]

    live_session :current_user,
      on_mount: [{LetItBidWeb.UserAuth, :mount_current_scope}] do
      live "/", AuctionLive.Index, :index
      live "/auctions/:id", AuctionLive.Show, :show
      live "/reports", ReportsLive.Index, :index
      live "/users/register", UserLive.Registration, :new
      live "/users/log-in", UserLive.Login, :new
      live "/users/log-in/:token", UserLive.Confirmation, :new
    end

    post "/users/log-in", UserSessionController, :create
    post "/users/demo", UserSessionController, :create_demo
    delete "/users/log-out", UserSessionController, :delete
  end
end
