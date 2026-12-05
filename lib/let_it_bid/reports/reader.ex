defmodule LetItBid.Reports.Reader do
  @moduledoc """
  The read-only database user that Metabase connects as. It can read the
  views in the `reporting` schema and nothing else: no table in `public`,
  so no emails or password hashes.

  Roles belong to the whole Postgres cluster rather than one database, so
  this is a Mix task's job (`mix reports.create_reader`), not a migration's.
  """

  alias LetItBid.Repo

  # DDL can't take bind parameters, so Postgres builds each statement with
  # format(): %I quotes an identifier and %L a literal, from bound values.
  @create_role "SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', $1::text, $2::text)"
  @alter_role "SELECT format('ALTER ROLE %I LOGIN PASSWORD %L', $1::text, $2::text)"
  @grants [
    "SELECT format('GRANT CONNECT ON DATABASE %I TO %I', current_database(), $1::text)",
    "SELECT format('GRANT USAGE ON SCHEMA reporting TO %I', $1::text)",
    "SELECT format('GRANT SELECT ON ALL TABLES IN SCHEMA reporting TO %I', $1::text)",
    "SELECT format('ALTER DEFAULT PRIVILEGES IN SCHEMA reporting GRANT SELECT ON TABLES TO %I', $1::text)"
  ]

  @doc """
  Creates the login role `name` with `password`, or sets the password if the
  role exists, and grants it read access to the `reporting` schema: the
  views there now, and any added later. Safe to run again.
  """
  @spec ensure(String.t(), String.t()) :: :ok
  def ensure(name, password) do
    {:ok, :granted} =
      Repo.transact(fn ->
        :ok =
          name
          |> role_statement()
          |> run_built([name, password])

        Enum.each(@grants, fn grant -> :ok = run_built(grant, [name]) end)
        {:ok, :granted}
      end)

    :ok
  end

  defp role_statement(name) do
    case Repo.query!("SELECT 1 FROM pg_roles WHERE rolname = $1", [name]) do
      %{rows: []} -> @create_role
      %{rows: [_role]} -> @alter_role
    end
  end

  # Builds a statement with format() and runs it. Not logged: the role
  # statements carry the password.
  defp run_built(builder, params) do
    %{rows: [[statement]]} = Repo.query!(builder, params, log: false)
    %{} = Repo.query!(statement, [], log: false)
    :ok
  end
end
