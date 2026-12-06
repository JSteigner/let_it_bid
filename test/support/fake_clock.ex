defmodule LetItBid.FakeClock do
  @moduledoc """
  A clock for tests: frozen while it runs, and moved forward only by
  `advance/1`, which sends the timers that come due. `config/test.exs`
  makes it `LetItBid.Clock`'s clock for the whole test environment, but
  while it isn't running every function uses real time, so only the tests
  that start it (through `LetItBid.AuctionsFixtures.freeze_clock/0`) see
  frozen time.

  Start it only in sync tests. ExUnit runs those after the async ones, one
  at a time, and `start_supervised!/1` stops the clock when the test ends,
  so no other test ever sees it.
  """

  @behaviour LetItBid.Clock

  use GenServer

  @doc "Starts the clock, frozen at the current real time."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_opts) do
    GenServer.start_link(__MODULE__, DateTime.utc_now(), name: __MODULE__)
  end

  @doc """
  Moves the clock forward by `ms` and sends every timer that is now due,
  earliest first, before it returns.
  """
  @spec advance(non_neg_integer()) :: :ok
  def advance(ms), do: GenServer.call(__MODULE__, {:advance, ms})

  @impl true
  def now, do: call_if_frozen(:now, &DateTime.utc_now/0)

  @impl true
  def send_after(pid, message, delay_ms) do
    call_if_frozen(
      {:send_after, pid, message, delay_ms},
      fn -> Process.send_after(pid, message, delay_ms) end
    )
  end

  @impl true
  def cancel_timer(timer) do
    # The timer may be a real one, set before the clock was frozen.
    :ok = Process.cancel_timer(timer, async: true, info: false)
    call_if_frozen({:cancel_timer, timer}, fn -> :ok end)
  end

  @impl true
  def init(now), do: {:ok, %{now: now, timers: [], next_seq: 0}}

  @impl true
  def handle_call(:now, _from, state), do: {:reply, state.now, state}

  # A timer that is already due (a 0 delay) fires before the reply.
  def handle_call({:send_after, pid, message, delay_ms}, _from, state) do
    {ref, state} = add_timer(state, pid, message, delay_ms)
    {:reply, ref, fire_due(state)}
  end

  def handle_call({:cancel_timer, ref}, _from, state) do
    timers = Enum.reject(state.timers, &(&1.ref == ref))
    {:reply, :ok, %{state | timers: timers}}
  end

  def handle_call({:advance, ms}, _from, state) do
    state = %{state | now: DateTime.add(state.now, ms, :millisecond)}
    {:reply, :ok, fire_due(state)}
  end

  defp call_if_frozen(request, when_not_frozen) do
    case GenServer.whereis(__MODULE__) do
      nil -> when_not_frozen.()
      clock -> GenServer.call(clock, request)
    end
  end

  defp add_timer(state, pid, message, delay_ms) do
    timer = %{
      due_us: DateTime.to_unix(state.now, :microsecond) + delay_ms * 1_000,
      seq: state.next_seq,
      ref: make_ref(),
      pid: pid,
      message: message
    }

    {timer.ref, %{state | timers: [timer | state.timers], next_seq: state.next_seq + 1}}
  end

  # Sends every timer due by now, earliest first (ties in the order they
  # were set). A timer for a process that has died is sent anyway; the
  # message is dropped.
  defp fire_due(state) do
    now_us = DateTime.to_unix(state.now, :microsecond)
    {due, pending} = Enum.split_with(state.timers, &(&1.due_us <= now_us))

    due
    |> Enum.sort_by(&{&1.due_us, &1.seq})
    |> Enum.each(&send(&1.pid, &1.message))

    %{state | timers: pending}
  end
end
