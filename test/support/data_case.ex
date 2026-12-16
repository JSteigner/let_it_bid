defmodule LetItBid.DataCase do
  @moduledoc """
  This module defines the setup for tests requiring
  access to the application's data layer.

  You may define functions here to be used as helpers in
  your tests.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use LetItBid.DataCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  alias Ecto.Adapters.SQL.Sandbox
  alias Ecto.Changeset

  alias LetItBid.Repo

  using do
    quote do
      alias LetItBid.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import LetItBid.AccountsFixtures
      import LetItBid.AuctionsFixtures
      import LetItBid.DataCase
    end
  end

  setup tags do
    LetItBid.DataCase.setup_sandbox(tags)
    :ok
  end

  @doc """
  Sets up the sandbox based on the test tags.
  """
  @spec setup_sandbox(map()) :: :ok
  def setup_sandbox(tags) do
    pid = Sandbox.start_owner!(Repo, shared: not tags[:async])
    on_exit(fn -> Sandbox.stop_owner(pid) end)
  end

  @doc """
  A helper that transforms changeset errors into a map of messages.

      assert {:error, changeset} = Accounts.create_user(%{password: "short"})
      assert "password is too short" in errors_on(changeset).password
      assert %{password: ["password is too short"]} = errors_on(changeset)

  """
  @spec errors_on(Changeset.t()) :: %{atom() => [String.t()]}
  def errors_on(changeset) do
    Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts
        |> Keyword.get(String.to_existing_atom(key), key)
        |> to_string()
      end)
    end)
  end

  @doc """
  A `:check` for `LetItBid.Repo.wait_until_ready/1` that fails its first
  `failures` calls, like a database still waking up, then succeeds. Each call
  sends `{:database_check, n}` to the test process, from whichever process
  makes it.
  """
  @spec flaky_database_check(non_neg_integer()) :: (-> :ok | {:error, :not_ready})
  def flaky_database_check(failures) do
    test = self()
    calls = :counters.new(1, [])

    fn ->
      :ok = :counters.add(calls, 1, 1)
      call = :counters.get(calls, 1)
      send(test, {:database_check, call})
      if call > failures, do: :ok, else: {:error, :not_ready}
    end
  end

  @doc """
  Waits until a process has handled every message sent to it so far, then
  returns the pid (so it can end a pipe). Use it instead of `Process.sleep/1`
  before checking what a process did.
  """
  @spec wait_until_idle(pid()) :: pid()
  def wait_until_idle(pid) do
    :sys.get_state(pid)
    pid
  end

  @doc """
  Runs `sql` as the database role `role`, inside a savepoint that's always
  rolled back, so a refused query doesn't abort the test's transaction and
  the role switch ends with it. Returns the query's result, or the error
  from switching role (when the role doesn't exist). `role` must be a test
  constant: it's written into the statement.
  """
  @spec as_role(String.t(), String.t()) :: {:ok, Postgrex.Result.t()} | {:error, Exception.t()}
  def as_role(role, sql) do
    {:error, result} =
      Repo.transact(fn ->
        case Repo.query(~s(SET LOCAL ROLE "#{role}")) do
          {:ok, _set} -> {:error, Repo.query(sql)}
          error -> {:error, error}
        end
      end)

    result
  end
end
