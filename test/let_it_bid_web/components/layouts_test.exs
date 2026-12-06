defmodule LetItBidWeb.LayoutsTest do
  use LetItBidWeb.ConnCase, async: true

  import Phoenix.Component

  alias LetItBid.Accounts
  alias LetItBid.Accounts.Scope

  describe "app/1" do
    test "links the LetItBid name to the home page" do
      assert [link] = find(render_app(), ~s|header a#site-home[href="/"]|)
      assert LazyHTML.text(link) =~ "LetItBid"
    end

    test "links to the sell an item page" do
      assert [link] = find(render_app(), ~s|header a#sell-item[href="/auctions/new"]|)
      assert LazyHTML.text(link) =~ "Sell an item"
    end

    test "offers visitors log in and register" do
      html = render_app()

      assert [_] = find(html, ~s|header a#log-in-link[href="/users/log-in"]|)
      assert [_] = find(html, ~s|header a#register-link[href="/users/register"]|)
      assert find(html, "#log-out-link") == []
    end

    test "shows a logged-in user their email, settings and log out" do
      scope = user_scope_fixture()
      html = render_app(scope)

      assert [name] = find(html, "header #account-name")
      assert LazyHTML.text(name) =~ scope.user.email
      assert [_] = find(html, ~s|header a#settings-link[href="/users/settings"]|)

      assert [_] =
               find(html, ~s|header a#log-out-link[href="/users/log-out"][data-method="delete"]|)

      assert find(html, "#log-in-link") == []
    end

    test "shows a demo user's fun name instead of their made-up email" do
      {:ok, user} = Accounts.create_demo_user()

      html =
        user
        |> Scope.for_user()
        |> render_app()

      assert [name] = find(html, "header #account-name")
      assert LazyHTML.text(name) =~ "#{user.demo_name} (demo)"
      refute LazyHTML.text(name) =~ user.email
    end

    test "gives a demo user log out but no settings, since their email is made up" do
      {:ok, user} = Accounts.create_demo_user()

      html =
        user
        |> Scope.for_user()
        |> render_app()

      assert [_] = find(html, "header a#log-out-link")
      assert find(html, "#settings-link") == []
    end

    test "has no Phoenix starter links or logo" do
      html = render_app()

      assert find(html, ~s|a[href*="phoenix"]|) == []
      assert find(html, ~s|img[src*="logo.svg"]|) == []
    end
  end

  describe "flash_group/1" do
    test "closes info, success and error flashes after 8 seconds" do
      assigns = %{flash: %{"info" => "Saved", "success" => "Done", "error" => "Oops"}}
      html = rendered_to_string(~H|<LetItBidWeb.Layouts.flash_group flash={@flash} />|)

      for id <- ~w[flash-info flash-success flash-error] do
        assert [_] = find(html, ~s|##{id}[phx-hook="AutoDismiss"][data-dismiss-after="8000"]|)
      end
    end

    test "keeps the connection banners up until the app reconnects" do
      assigns = %{}
      html = rendered_to_string(~H|<LetItBidWeb.Layouts.flash_group flash={%{}} />|)

      assert [_, _] = find(html, "#client-error, #server-error")
      assert find(html, "#client-error[phx-hook], #server-error[phx-hook]") == []
    end
  end

  describe "root layout" do
    test "titles the page LetItBid, without the Phoenix suffix", %{conn: conn} do
      html =
        conn
        |> get(~p"/")
        |> html_response(200)

      assert [title] = find(html, "title")

      text =
        title
        |> LazyHTML.text()
        |> String.trim()

      assert text == "LetItBid"
    end

    test "has no account links outside the header", %{conn: conn} do
      html =
        conn
        |> get(~p"/")
        |> html_response(200)

      assert [_] = find(html, ~s|a[href="/users/log-in"]|)
      assert [_] = find(html, ~s|header a[href="/users/log-in"]|)
    end
  end

  defp render_app(scope \\ nil) do
    assigns = %{scope: scope}

    rendered_to_string(~H"""
    <LetItBidWeb.Layouts.app flash={%{}} current_scope={@scope}>content</LetItBidWeb.Layouts.app>
    """)
  end

  defp find(html, selector) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query(selector)
    |> Enum.to_list()
  end
end
