defmodule LetItBid.Release do
  @moduledoc """
  Database tasks for a release, where Mix isn't available. Each one starts
  only the Repo, not the whole app.

      bin/migrate                                       # what deploys run
      bin/let_it_bid eval "LetItBid.Release.seed_history()"
  """

  alias Ecto.Migrator

  alias LetItBid.Repo
  alias LetItBid.Reports.History

  @app :let_it_bid

  @doc """
  Runs every pending migration for each repo.
  """
  @spec migrate() :: :ok
  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Migrator.with_repo(repo, &Migrator.run(&1, :up, all: true))
    end

    :ok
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

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    {:ok, _} = Application.ensure_all_started(:ssl)
    :ok = Application.ensure_loaded(@app)
  end
end
