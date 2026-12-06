defmodule LetItBidWeb.UserLive.Login do
  @moduledoc """
  Log-in page: request a magic link by email, or log in with a password.
  Without email login (`LetItBid.Accounts.email_login?/0`, off in
  production) it shows only the demo user button. The markup is in
  `login.html.heex`.
  """

  use LetItBidWeb, :live_view

  require Logger

  alias LetItBid.Accounts

  @impl true
  def mount(_params, _session, socket) do
    email =
      Phoenix.Flash.get(socket.assigns.flash, :email) ||
        get_in(socket.assigns, [:current_scope, Access.key(:user), Access.key(:email)])

    form = to_form(%{"email" => email}, as: "user")

    {:ok, assign(socket, form: form, trigger_submit: false, email_login: Accounts.email_login?())}
  end

  @impl true
  # Without email login the forms aren't rendered, so only a hand-made
  # event gets here; ignore it rather than try to send mail.
  def handle_event("submit_magic", _params, %{assigns: %{email_login: false}} = socket),
    do: {:noreply, socket}

  def handle_event("submit_password", _params, socket) do
    {:noreply, assign(socket, :trigger_submit, true)}
  end

  def handle_event("submit_magic", %{"user" => %{"email" => email}}, socket) do
    if user = Accounts.get_user_by_email(email) do
      send_login_instructions(user)
    end

    # Same message whether or not the email exists or was sent, so the page
    # never reveals which emails have accounts.
    info =
      "If your email is in our system, you will receive instructions for logging in shortly."

    {:noreply,
     socket
     |> put_flash(:info, info)
     |> push_navigate(to: ~p"/users/log-in")}
  end

  defp send_login_instructions(user) do
    case Accounts.deliver_login_instructions(user, &url(~p"/users/log-in/#{&1}")) do
      {:ok, _email} ->
        :ok

      {:error, reason} ->
        Logger.error("Failed to send login email to user #{user.id}: #{inspect(reason)}")
    end
  end

  defp local_mail_adapter? do
    Application.get_env(:let_it_bid, LetItBid.Mailer)[:adapter] == Swoosh.Adapters.Local
  end

  defp login_subtitle(%{current_scope: nil, email_login: false} = assigns) do
    ~H"""
    No account needed: try it as a demo user.
    """
  end

  defp login_subtitle(%{current_scope: nil} = assigns) do
    ~H"""
    Don't have an account?
    <.link navigate={~p"/users/register"} class="font-semibold text-brand hover:underline">
      Sign up
    </.link>
    for an account now.
    """
  end

  defp login_subtitle(assigns) do
    ~H"""
    You need to reauthenticate to perform sensitive actions on your account.
    """
  end
end
