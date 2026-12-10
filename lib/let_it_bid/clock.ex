defmodule LetItBid.Clock do
  @moduledoc """
  The time, as the auctions see it: the current time, the timers that
  close an auction, and the auction room's restart-banner timer.

  The auction server, `LetItBid.Auctions` and the auction room ask this
  module instead of calling `DateTime.utc_now/0` and `Process.send_after/3`
  themselves, so tests can stop time and move it forward instead of waiting
  for a real timer. Each call goes to the module set in
  `config :let_it_bid, :clock` (read at runtime), `LetItBid.Clock.System`
  by default.
  """

  @doc "The current time."
  @callback now() :: DateTime.t()

  @doc "Sends `message` to `pid` after `delay_ms`. Returns a ref for `cancel_timer/1`."
  @callback send_after(pid(), term(), non_neg_integer()) :: reference()

  @doc "Cancels a timer from `send_after/3`. A timer that already fired is fine."
  @callback cancel_timer(reference()) :: :ok

  @doc "The current time, from the configured clock."
  @spec now() :: DateTime.t()
  def now, do: impl().now()

  @doc """
  Sends `message` to `pid` after `delay_ms`, using the configured clock.
  Returns a ref for `cancel_timer/1`.
  """
  @spec send_after(pid(), term(), non_neg_integer()) :: reference()
  def send_after(pid, message, delay_ms), do: impl().send_after(pid, message, delay_ms)

  @doc "Cancels a timer from `send_after/3`, using the configured clock."
  @spec cancel_timer(reference()) :: :ok
  def cancel_timer(timer), do: impl().cancel_timer(timer)

  defp impl, do: Application.get_env(:let_it_bid, :clock, LetItBid.Clock.System)
end
