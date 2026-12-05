defmodule Mix.Tasks.Reports.SetupMetabase do
  @moduledoc """
  Sets up the LetItBid dashboard in a running Metabase. See
  `LetItBid.Reports.Metabase`. Start Metabase and create the reporting user
  first:

      docker compose up -d metabase
      REPORTS_READER_PASSWORD=... mix reports.create_reader

  Then:

      METABASE_ADMIN_EMAIL=... METABASE_ADMIN_PASSWORD=... \\
        REPORTS_READER_PASSWORD=... mix reports.setup_metabase

  Passwords come from environment variables, never the command line, so
  they stay out of shell history. Options:

    * `--url`: Metabase's address, default `http://localhost:3000`
    * `--reader`: the reporting user, default `reports_reader`

  Metabase reaches Postgres at `host.docker.internal`, on the port and
  database from the Repo config. A second run updates the dashboard instead
  of duplicating it.
  """

  use Mix.Task

  alias LetItBid.Repo
  alias LetItBid.Reports.Metabase

  @shortdoc "Sets up the LetItBid dashboard in Metabase"
  @requirements ["app.config"]

  @default_url "http://localhost:3000"
  @default_reader "reports_reader"

  # Only talks HTTP: it reads the Repo's config but doesn't start the Repo.
  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: [url: :string, reader: :string])
    admin_email = env!("METABASE_ADMIN_EMAIL")
    admin_password = env!("METABASE_ADMIN_PASSWORD")
    reader_password = env!("REPORTS_READER_PASSWORD")
    repo = Repo.config()

    {:ok, _started} = Application.ensure_all_started(:req)

    setup_options = [
      url: Keyword.get(opts, :url, @default_url),
      admin_email: admin_email,
      admin_password: admin_password,
      database: [
        host: "host.docker.internal",
        port: Keyword.get(repo, :port, 5432),
        dbname: Keyword.fetch!(repo, :database),
        user: Keyword.get(opts, :reader, @default_reader),
        password: reader_password
      ]
    ]

    case Metabase.setup(setup_options) do
      {:ok, %{dashboard_url: url}} -> Mix.shell().info("Dashboard ready: #{url}")
      {:error, reason} -> Mix.raise("Metabase setup failed. #{Metabase.error_message(reason)}")
    end
  end

  defp env!(name) do
    case System.get_env(name) do
      blank when blank in [nil, ""] -> Mix.raise("Set #{name} before running this task.")
      value -> value
    end
  end
end
