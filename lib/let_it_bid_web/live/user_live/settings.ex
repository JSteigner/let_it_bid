defmodule LetItBidWeb.UserLive.Settings do
  @moduledoc """
  Account settings: change email (confirmed by link) and password.
  Requires a recent login (sudo mode). Demo users are sent back to the
  auction list. The markup is in `settings.html.heex`.
  """

  use LetItBidWeb, :live_view

  require Logger

  alias LetItBid.Accounts

  on_mount {LetItBidWeb.UserAuth, :require_sudo_mode}

  @impl true
  # A demo user's email is made up and they have no password, so there's
  # nothing to change, and a change-email link would go nowhere.
  def mount(_params, _session, %{assigns: %{current_scope: %{user: %{demo: true}}}} = socket) do
    {:ok,
     socket
     |> put_flash(:info, "Demo users have no account settings to change.")
     |> redirect(to: ~p"/")}
  end

  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Accounts.update_user_email(socket.assigns.current_scope.user, token) do
        {:ok, _user} ->
          put_flash(socket, :info, "Email changed successfully.")

        {:error, _} ->
          put_flash(socket, :error, "Email change link is invalid or it has expired.")
      end

    {:ok, push_navigate(socket, to: ~p"/users/settings")}
  end

  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user
    email_changeset = Accounts.change_user_email(user, %{}, validate_unique: false)
    password_changeset = Accounts.change_user_password(user, %{}, hash_password: false)

    socket =
      socket
      |> assign(:current_email, user.email)
      |> assign(:email_form, to_form(email_changeset))
      |> assign(:password_form, to_form(password_changeset))
      |> assign(:trigger_submit, false)

    {:ok, socket}
  end

  @impl true
  def handle_event("validate_email", params, socket) do
    %{"user" => user_params} = params

    email_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_email(user_params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form)}
  end

  def handle_event("update_email", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)

    confirm_url = &url(~p"/users/settings/confirm-email/#{&1}")

    case Accounts.request_email_change(user, user_params, confirm_url) do
      {:ok, _email} ->
        info = "A link to confirm your email change has been sent to the new address."
        {:noreply, put_flash(socket, :info, info)}

      {:error, {:delivery_failed, reason}} ->
        Logger.error(
          "Failed to send email change confirmation to user #{user.id}: #{inspect(reason)}"
        )

        error = "We couldn't send the confirmation email. Please try again."
        {:noreply, put_flash(socket, :error, error)}

      {:error, changeset} ->
        {:noreply, assign(socket, :email_form, to_form(changeset))}
    end
  end

  def handle_event("validate_password", params, socket) do
    %{"user" => user_params} = params

    password_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_password(user_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  def handle_event("update_password", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)

    case Accounts.change_user_password(user, user_params) do
      %{valid?: true} = changeset ->
        {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

      changeset ->
        {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
    end
  end
end
