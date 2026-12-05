defmodule Mix.Tasks.Reports.SetupMetabaseTest do
  # Mix.shell/1 and environment variables are global, so this can't run
  # alongside other tests.
  use ExUnit.Case, async: false

  alias Mix.Error
  alias Plug.Conn
  alias Req.Test

  alias LetItBid.Reports.Metabase
  alias Mix.Tasks.Reports.SetupMetabase

  @env %{
    "METABASE_ADMIN_EMAIL" => "admin@example.com",
    "METABASE_ADMIN_PASSWORD" => "admin-secret",
    "REPORTS_READER_PASSWORD" => "reader-secret"
  }

  setup do
    previous = Map.new(@env, fn {name, _value} -> {name, System.get_env(name)} end)
    System.put_env(@env)
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      Enum.each(previous, &restore_env/1)
    end)
  end

  test "sets up the dashboard as the reader and prints its URL" do
    stub_metabase(%{"valid" => true})

    SetupMetabase.run(["--url", "http://metabase.test", "--reader", "metabase_reader"])

    assert_received {:mix_shell, :info, ["Dashboard ready: http://metabase.test/dashboard/5"]}
    assert_received {:request, "POST", "/api/session", login}
    assert_received {:request, "POST", "/api/database/validate", %{"details" => validate}}

    assert %{"username" => "admin@example.com", "password" => "admin-secret"} = login

    assert %{
             "host" => "host.docker.internal",
             "port" => 5432,
             "dbname" => "let_it_bid_test",
             "user" => "metabase_reader",
             "password" => "reader-secret"
           } = validate["details"]
  end

  test "uses localhost:3000 and reports_reader by default" do
    stub_metabase(%{"valid" => true})

    SetupMetabase.run([])

    assert_received {:mix_shell, :info, ["Dashboard ready: http://localhost:3000/dashboard/5"]}
    assert_received {:request, "POST", "/api/database/validate", %{"details" => validate}}
    assert %{"user" => "reports_reader"} = validate["details"]
  end

  test "stops with the reason when setup fails" do
    stub_metabase(%{"valid" => false, "message" => "password authentication failed"})

    assert_raise Error, ~r/reporting user: password authentication failed/, fn ->
      SetupMetabase.run([])
    end
  end

  for name <- ~w[METABASE_ADMIN_EMAIL METABASE_ADMIN_PASSWORD REPORTS_READER_PASSWORD] do
    test "stops when #{name} isn't set" do
      System.delete_env(unquote(name))

      assert_raise Error, ~r/#{unquote(name)}/, fn -> SetupMetabase.run([]) end
    end

    test "stops when #{name} is empty" do
      System.put_env(unquote(name), "")

      assert_raise Error, ~r/#{unquote(name)}/, fn -> SetupMetabase.run([]) end
    end
  end

  # A Metabase that's already set up and empty, answering validate with
  # `validate`. Metabase's own behavior is tested in metabase_test.exs; this
  # only needs setup/1 to get through.
  defp stub_metabase(validate) do
    test = self()

    Test.stub(Metabase, fn conn ->
      {:ok, raw_body, conn} = Conn.read_body(conn)
      send(test, {:request, conn.method, conn.request_path, decode(raw_body)})
      Test.json(conn, answer(conn.method, conn.request_path, validate))
    end)
  end

  defp answer("POST", "/api/database/validate", validate), do: validate
  defp answer("GET", path, _validate) when path in ["/api/card", "/api/dashboard"], do: []

  defp answer(_method, _path, _validate),
    do: %{"status" => "ok", "has-user-setup" => true, "id" => 5, "data" => []}

  defp decode(""), do: nil
  defp decode(raw_body), do: JSON.decode!(raw_body)

  defp restore_env({name, nil}), do: System.delete_env(name)
  defp restore_env({name, value}), do: System.put_env(name, value)
end
