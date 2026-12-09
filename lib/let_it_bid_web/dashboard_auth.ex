defmodule LetItBidWeb.DashboardAuth do
  @moduledoc """
  Guards LiveDashboard with HTTP basic auth.

  It reads `config :let_it_bid, :dashboard_auth` on every request:

    * `[username: ..., password: ...]` asks for those credentials (production
      sets them from the `DASHBOARD_USERNAME` and `DASHBOARD_PASSWORD`
      secrets);
    * `false` lets everyone in (development only);
    * unset keeps the dashboard locked, so a deploy without the secrets
      never exposes it.
  """

  @behaviour Plug

  import Plug.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    :let_it_bid
    |> Application.get_env(:dashboard_auth)
    |> authorize(conn)
  end

  defp authorize(false, conn), do: conn

  defp authorize([username: _, password: _] = credentials, conn),
    do: Plug.BasicAuth.basic_auth(conn, credentials)

  defp authorize(nil, conn) do
    conn
    |> send_resp(401, "Unauthorized")
    |> halt()
  end
end
