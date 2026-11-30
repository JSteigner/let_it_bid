defmodule LetItBidWeb.UserLive.Confirmation do
  @moduledoc """
  Magic-link landing page. Confirms the account on first use and logs the user in.
  The markup is in `confirmation.html.heex`.
  """

  use LetItBidWeb, :live_view

  alias LetItBid.Accounts

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    if user = Accounts.get_user_by_magic_link_token(token) do
      form = to_form(%{"token" => token}, as: "user")

      {:ok, assign(socket, user: user, form: form, trigger_submit: false),
       temporary_assigns: [form: nil]}
    else
      {:ok,
       socket
       |> put_flash(:error, "Magic link is invalid or it has expired.")
       |> push_navigate(to: ~p"/users/log-in")}
    end
  end

  @impl true
  def handle_event("submit", %{"user" => params}, socket) do
    {:noreply, assign(socket, form: to_form(params, as: "user"), trigger_submit: true)}
  end

  defp login_buttons(%{current_scope: nil} = assigns) do
    ~H"""
    <.button
      name={@form[:remember_me].name}
      value="true"
      phx-disable-with="Logging in..."
      class="btn btn-primary w-full"
    >
      Keep me logged in on this device
    </.button>
    <.button phx-disable-with="Logging in..." class="btn btn-primary btn-soft w-full mt-2">
      Log me in only this time
    </.button>
    """
  end

  defp login_buttons(assigns) do
    ~H"""
    <.button phx-disable-with="Logging in..." class="btn btn-primary w-full">
      Log in
    </.button>
    """
  end
end
