defmodule LetItBid.Clock.System do
  @moduledoc """
  The real clock: `DateTime.utc_now/0` and the process timers of the
  runtime. The default for `LetItBid.Clock`.
  """

  @behaviour LetItBid.Clock

  @impl true
  def now, do: DateTime.utc_now()

  @impl true
  def send_after(pid, message, delay_ms), do: Process.send_after(pid, message, delay_ms)

  @impl true
  def cancel_timer(timer), do: Process.cancel_timer(timer, async: true, info: false)
end
