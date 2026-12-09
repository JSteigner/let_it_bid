defmodule LetItBidWeb.DashboardAuthTest do
  # Not async: the tests change the :dashboard_auth application env.
  use LetItBidWeb.ConnCase, async: false

  alias Plug.BasicAuth

  alias LetItBidWeb.DashboardAuth

  setup do
    original = Application.fetch_env(:let_it_bid, :dashboard_auth)
    on_exit(fn -> restore_dashboard_auth(original) end)
  end

  describe "call/2" do
    test "stays locked when no credentials are configured", %{conn: conn} do
      Application.delete_env(:let_it_bid, :dashboard_auth)

      conn =
        conn
        |> put_req_header("authorization", BasicAuth.encode_basic_auth("anyone", "anything"))
        |> DashboardAuth.call([])

      assert conn.halted
      assert conn.status == 401
    end

    test "asks for credentials when none are sent", %{conn: conn} do
      use_credentials("dash", "right-password")

      conn = DashboardAuth.call(conn, [])

      assert conn.halted
      assert conn.status == 401
      assert [_challenge] = get_resp_header(conn, "www-authenticate")
    end

    test "turns away the wrong password", %{conn: conn} do
      use_credentials("dash", "right-password")

      conn =
        conn
        |> put_req_header("authorization", BasicAuth.encode_basic_auth("dash", "wrong"))
        |> DashboardAuth.call([])

      assert conn.halted
      assert conn.status == 401
    end

    test "lets the right credentials through", %{conn: conn} do
      use_credentials("dash", "right-password")

      conn =
        conn
        |> put_req_header("authorization", BasicAuth.encode_basic_auth("dash", "right-password"))
        |> DashboardAuth.call([])

      refute conn.halted
    end

    test "lets everyone in when it's turned off", %{conn: conn} do
      Application.put_env(:let_it_bid, :dashboard_auth, false)

      conn = DashboardAuth.call(conn, [])

      refute conn.halted
    end
  end

  describe "the /admin/dashboard route" do
    test "needs the configured credentials", %{conn: conn} do
      use_credentials("dash", "right-password")

      anonymous = get(conn, ~p"/admin/dashboard")
      assert anonymous.status == 401

      authorized =
        conn
        |> put_req_header("authorization", BasicAuth.encode_basic_auth("dash", "right-password"))
        |> get(~p"/admin/dashboard")

      assert redirected_to(authorized) =~ "/admin/dashboard/home"
    end
  end

  defp use_credentials(username, password),
    do: Application.put_env(:let_it_bid, :dashboard_auth, username: username, password: password)

  defp restore_dashboard_auth({:ok, value}),
    do: Application.put_env(:let_it_bid, :dashboard_auth, value)

  defp restore_dashboard_auth(:error), do: Application.delete_env(:let_it_bid, :dashboard_auth)
end
