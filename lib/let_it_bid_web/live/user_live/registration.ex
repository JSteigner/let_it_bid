defmodule LetItBidWeb.UserLive.Registration do
  @moduledoc """
  Sign-up page. Registers a user by email and sends a magic link to confirm it.
  Without email login (`LetItBid.Accounts.email_login?/0`, off in
  production) it redirects to the log-in page. The markup is in
  `registration.html.heex`.
  """

  use LetItBidWeb, :live_view

  alias LetItBid.Accounts
  alias LetItBid.Accounts.User

  @impl true
  def mount(_params, _session, %{assigns: %{current_scope: %{user: user}}} = socket)
      when not is_nil(user) do
    {:ok, redirect(socket, to: LetItBidWeb.UserAuth.signed_in_path(socket))}
  end

  def mount(_params, _session, socket) do
    mount_if_email_login(socket, Accounts.email_login?())
  end

  @impl true
  def handle_event("save", %{"user" => user_params}, socket) do
    case Accounts.register_user(user_params) do
      {:ok, user} ->
        {:ok, _} =
          Accounts.deliver_login_instructions(
            user,
            &url(~p"/users/log-in/#{&1}")
          )

        {:noreply,
         socket
         |> put_flash(
           :info,
           "An email was sent to #{user.email}, please access it to confirm your account."
         )
         |> push_navigate(to: ~p"/users/log-in")}

      {:error, changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  def handle_event("validate", %{"user" => user_params}, socket) do
    changeset = Accounts.change_user_email(%User{}, user_params, validate_unique: false)
    {:noreply, assign_form(socket, changeset, action: :validate)}
  end

  # Sign-up sends a confirmation email, so without email login (production)
  # the demo user on the log-in page is the way in.
  defp mount_if_email_login(socket, false) do
    {:ok,
     socket
     |> put_flash(:info, "Sign-up is turned off here. Try it as a demo user.")
     |> redirect(to: ~p"/users/log-in")}
  end

  defp mount_if_email_login(socket, true) do
    changeset = Accounts.change_user_email(%User{}, %{}, validate_unique: false)

    {:ok, assign_form(socket, changeset), temporary_assigns: [form: nil]}
  end

  defp assign_form(socket, changeset, opts \\ []) do
    form = to_form(changeset, Keyword.put(opts, :as, "user"))
    assign(socket, form: form)
  end
end
