defmodule LetItBid.Release do
  @moduledoc """
  Database tasks for a release, where Mix isn't available. Each one starts
  only the Repo, not the whole app.

      bin/migrate                                       # what deploys run
      bin/let_it_bid eval "LetItBid.Release.seed_history()"
  """

  require Logger

  alias Ecto.Migrator

  alias LetItBid.Repo
  alias LetItBid.Reports.History

  @app :let_it_bid

  # About 90 seconds in all at worst (each failed call waits about 6 s for a
  # connection), well inside Fly's 5-minute release_command timeout.
  @db_attempts 10
  @db_retry_delay_ms 3_000

  @doc """
  Runs every pending migration for each repo, retrying while the database
  wakes up (see `with_db_retries/2`).
  """
  @spec migrate() :: :ok
  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} =
        with_db_retries(fn -> Migrator.with_repo(repo, &Migrator.run(&1, :up, all: true)) end)
    end

    :ok
  end

  @doc """
  Calls `fun`, and calls it again after a pause when it raises
  `DBConnection.ConnectionError`, so a database that is still waking up
  (Fly pauses an idle Postgres) doesn't fail the deploy. Other errors are
  raised right away. Once the attempts run out, the last connection error
  is raised.

  Options: `:attempts` (calls in all, default 10) and `:delay_ms` (the
  pause between calls, default 3 seconds).
  """
  @spec with_db_retries((-> result), keyword()) :: result when result: term()
  def with_db_retries(fun, opts \\ []) do
    attempts = Keyword.get(opts, :attempts, @db_attempts)
    delay_ms = Keyword.get(opts, :delay_ms, @db_retry_delay_ms)
    retry(fun, attempts, delay_ms)
  end

  @doc """
  Rolls `repo` back down to and including migration `version`.
  """
  @spec rollback(module(), integer()) :: :ok
  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Migrator.with_repo(repo, &Migrator.run(&1, :down, to: version))
    :ok
  end

  @doc """
  Seeds the reporting history once (see `LetItBid.Reports.History.seed/1`,
  which takes the same options). Release counterpart of
  `mix reports.seed_history`.
  """
  @spec seed_history(keyword()) :: {:ok, History.counts()} | {:error, :already_seeded}
  def seed_history(opts \\ []) do
    load_app()
    {:ok, result, _} = Migrator.with_repo(Repo, fn _repo -> History.seed(opts) end)
    result
  end

  defp retry(fun, 1, _delay_ms), do: fun.()

  # A release task is a system boundary: a database that isn't up yet is an
  # expected, temporary condition here, so rescue it and try again.
  defp retry(fun, attempts_left, delay_ms) do
    fun.()
  rescue
    error in DBConnection.ConnectionError ->
      Logger.warning(
        "Database not reachable (#{Exception.message(error)}), retrying in " <>
          "#{delay_ms} ms (#{attempts_left - 1} attempt(s) left)"
      )

      Process.sleep(delay_ms)
      retry(fun, attempts_left - 1, delay_ms)
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    {:ok, _} = Application.ensure_all_started(:ssl)
    :ok = Application.ensure_loaded(@app)
  end
end
