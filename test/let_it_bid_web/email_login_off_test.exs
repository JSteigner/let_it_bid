defmodule LetItBidWeb.EmailLoginOffTest do
  # Not async: turns off the global `:email_login` flag, as production does.
  # ExUnit runs sync modules after the async ones and one at a time, so no
  # other test sees the change.
  use LetItBidWeb.ConnCase, async: false

  alias LetItBid.Accounts.UserToken
  alias LetItBid.Repo

  setup do
    original = Application.fetch_env!(:let_it_bid, :email_login)
    Application.put_env(:let_it_bid, :email_login, false)
    on_exit(fn -> Application.put_env(:let_it_bid, :email_login, original) end)
  end

  describe "header" do
    test "offers visitors the demo button instead of log in and register", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/")

      assert has_element?(
               lv,
               ~s|header #header-demo-login-form[action="/users/demo"][method="post"]|
             )

      refute has_element?(lv, "#log-in-link")
      refute has_element?(lv, "#register-link")
    end
  end

  describe "log-in page" do
    test "shows only the demo button", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      assert has_element?(lv, "main #demo-login-form")
      refute has_element?(lv, "#login_form_magic")
      refute has_element?(lv, "#login_form_password")
      refute has_element?(lv, ~s|main a[href="/users/register"]|)
    end

    test "ignores a magic-link request sent anyway", %{conn: conn} do
      user = user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      result = render_hook(lv, "submit_magic", %{"user" => %{"email" => user.email}})

      assert is_binary(result)
      refute Repo.get_by(UserToken, user_id: user.id, context: "login")
    end
  end

  describe "registration page" do
    test "redirects to the log-in page", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/users/log-in", flash: flash}}} =
               live(conn, ~p"/users/register")

      assert flash["info"] =~ "demo user"
    end
  end
end
