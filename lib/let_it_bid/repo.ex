defmodule LetItBid.Repo do
  @moduledoc """
  The Postgres repository. Contexts query through it. At boot, the
  application waits for the database with `wait_at_boot/1` before starting
  anything else, and the boot jobs (the `Rehydrator` and the demo processes)
  call `wait_until_ready/1` before their first query, in case they restart
  later while it's unreachable.
  """

  use Ecto.Repo,
    otp_app: :let_it_bid,
    adapter: Ecto.Adapters.Postgres

  require Logger

  @typedoc """
  Options for `wait_until_ready/1`:
  `:attempts` (default 60), `:interval_ms` between attempts (default 1_000),
  and `:check`, the function that asks the database (default `SELECT 1`).
  """
  @type wait_option ::
          {:attempts, pos_integer()}
          | {:interval_ms, non_neg_integer()}
          | {:check, (-> :ok | {:error, term()})}

  @doc """
  Waits until the database answers, then returns `:ok`.

  A paused database (Fly pauses an idle one) can take several seconds to
  wake, and queries fail until it does. Boot jobs call this first, so they
  wait instead of crashing and taking the application down with them. Logs a
  warning for each failed attempt and raises after the last one, so a
  database that stays down still stops the application.
  """
  @spec wait_until_ready([wait_option()]) :: :ok
  def wait_until_ready(opts \\ []) do
    attempts = Keyword.get(opts, :attempts, 60)
    interval_ms = Keyword.get(opts, :interval_ms, 1_000)
    check = Keyword.get(opts, :check, &select_one/0)

    wait_until_ready(check, 1, attempts, interval_ms)
  end

  @doc """
  Waits until the database answers, then returns `:ignore`. A boot step in
  the supervision tree.

  The application starts it right after the Repo. A supervisor starts its
  children one at a time, so nothing after it, the Endpoint included, starts
  until the database answers: the web server opens its port only once
  queries can work, and requests never wait on a waking database. Returning
  `:ignore` tells the supervisor there's no process to keep. Takes the same
  options as `wait_until_ready/1` and, like it, raises after the last
  attempt, which stops the boot.
  """
  @spec wait_at_boot([wait_option()]) :: :ignore
  def wait_at_boot(opts) do
    :ok = wait_until_ready(opts)
    :ignore
  end

  defp wait_until_ready(check, attempt, attempts, interval_ms) do
    result = check.()
    retry_unless_ready(result, check, attempt, attempts, interval_ms)
  end

  defp retry_unless_ready(:ok, _check, _attempt, _attempts, _interval_ms), do: :ok

  defp retry_unless_ready({:error, reason}, _check, attempts, attempts, _interval_ms) do
    raise "The database isn't answering after #{attempts} attempts: #{inspect(reason)}"
  end

  # The reason is left out: Ecto's connection error is several lines long,
  # and a waking database repeats it on every attempt.
  defp retry_unless_ready({:error, _reason}, check, attempt, attempts, interval_ms) do
    Logger.warning("Waiting for the database (attempt #{attempt} of #{attempts})")

    Process.sleep(interval_ms)
    wait_until_ready(check, attempt + 1, attempts, interval_ms)
  end

  defp select_one do
    case query("SELECT 1") do
      {:ok, _result} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end
end
