defmodule Mix.Tasks.Reports.CreateReader do
  @moduledoc """
  Creates the read-only database user that Metabase connects as, or sets
  its password if it exists. See `LetItBid.Reports.Reader`. The password
  comes from `REPORTS_READER_PASSWORD`, never from the command line, so it
  stays out of shell history.

      REPORTS_READER_PASSWORD=... mix reports.create_reader
      REPORTS_READER_PASSWORD=... mix reports.create_reader --name metabase_reader
  """

  use Mix.Task

  alias LetItBid.Repo
  alias LetItBid.Reports.Reader

  @shortdoc "Creates the read-only reporting database user"
  @requirements ["app.config"]

  @default_name "reports_reader"

  # Starts only the Repo, like reports.seed_history, so it can run next to a
  # dev server.
  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: [name: :string])
    name = Keyword.get(opts, :name, @default_name)
    password = password!()

    {:ok, :ok, _started} =
      Ecto.Migrator.with_repo(Repo, fn _repo -> Reader.ensure(name, password) end)

    Mix.shell().info("The #{name} role can now read the reporting views.")
  end

  defp password! do
    case System.get_env("REPORTS_READER_PASSWORD") do
      blank when blank in [nil, ""] ->
        Mix.raise("Set REPORTS_READER_PASSWORD to the password for the reporting user.")

      password ->
        password
    end
  end
end
