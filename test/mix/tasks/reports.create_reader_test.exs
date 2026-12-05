defmodule Mix.Tasks.Reports.CreateReaderTest do
  # Mix.shell/1 and environment variables are global, and roles are
  # cluster-wide, so this can't run alongside other tests.
  use LetItBid.DataCase, async: false

  alias Mix.Error

  alias LetItBid.Repo
  alias Mix.Tasks.Reports.CreateReader

  @env "REPORTS_READER_PASSWORD"

  setup do
    previous = System.get_env(@env)
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      restore_env(previous)
    end)
  end

  test "creates the role named by --name and says so" do
    System.put_env(@env, "task-secret")

    CreateReader.run(["--name", "reports_reader_task_test"])

    assert_received {:mix_shell, :info,
                     ["The reports_reader_task_test role can now read the reporting views."]}

    assert role_exists?("reports_reader_task_test")
  end

  test "names the role reports_reader by default" do
    System.put_env(@env, "task-secret")

    CreateReader.run([])

    assert_received {:mix_shell, :info,
                     ["The reports_reader role can now read the reporting views."]}

    assert role_exists?("reports_reader")
  end

  test "stops when REPORTS_READER_PASSWORD isn't set" do
    System.delete_env(@env)

    assert_raise Error, ~r/REPORTS_READER_PASSWORD/, fn -> CreateReader.run([]) end
  end

  test "stops when REPORTS_READER_PASSWORD is empty" do
    System.put_env(@env, "")

    assert_raise Error, ~r/REPORTS_READER_PASSWORD/, fn -> CreateReader.run([]) end
  end

  defp role_exists?(name) do
    %{rows: rows} = Repo.query!("SELECT 1 FROM pg_roles WHERE rolname = $1", [name])
    rows != []
  end

  defp restore_env(nil), do: System.delete_env(@env)
  defp restore_env(value), do: System.put_env(@env, value)
end
