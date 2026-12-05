defmodule LetItBid.Reports.MetabaseTest do
  use ExUnit.Case, async: true

  alias Plug.Conn
  alias Req.{Test, TransportError}

  alias LetItBid.Reports.{Chart, Metabase}

  @options [
    url: "http://metabase.test",
    admin_email: "admin@example.com",
    admin_password: "admin-secret",
    database: [
      host: "host.docker.internal",
      port: 5432,
      dbname: "let_it_bid_dev",
      user: "reports_reader",
      password: "reader-secret"
    ],
    wait: [attempts: 2, interval_ms: 0]
  ]

  # What a fresh Metabase install answers, before any overrides.
  @fresh_install [
    health: "ok",
    setup_done: false,
    validate: %{"valid" => true},
    databases: [%{"id" => 1, "name" => "Sample Database"}],
    cards: [%{"id" => 1, "name" => "Orders"}],
    dashboards: [%{"id" => 1, "name" => "E-commerce Insights"}],
    fail: nil,
    transport_error: nil
  ]

  describe "setup/1 signing in" do
    test "runs Metabase's first-run setup on a fresh install" do
      stub_metabase()

      assert {:ok, _dashboard} = Metabase.setup(@options)

      requests = requests()

      assert [setup] = bodies(requests, "POST", "/api/setup")

      assert %{
               "token" => "setup-token",
               "user" => %{"email" => "admin@example.com", "password" => "admin-secret"},
               "prefs" => %{"allow_tracking" => false}
             } = setup

      assert bodies(requests, "POST", "/api/session") == []
    end

    test "logs in when Metabase is already set up" do
      stub_metabase(setup_done: true)

      assert {:ok, _dashboard} = Metabase.setup(@options)

      requests = requests()

      assert [%{"username" => "admin@example.com", "password" => "admin-secret"}] =
               bodies(requests, "POST", "/api/session")

      assert bodies(requests, "POST", "/api/setup") == []
    end

    test "sends the session on every call after signing in" do
      stub_metabase(setup_done: true)

      {:ok, _dashboard} = Metabase.setup(@options)

      {before_login, [_login | after_login]} =
        Enum.split_while(requests(), &(&1.path != "/api/session"))

      assert Enum.all?(before_login, &(&1.session == []))
      assert length(after_login) > 10
      assert Enum.all?(after_login, &(&1.session == ["session-id"]))
    end
  end

  describe "setup/1 connecting to Postgres" do
    test "stops before creating anything when Metabase can't connect as the reader" do
      stub_metabase(
        setup_done: true,
        validate: %{"valid" => false, "message" => "password authentication failed"}
      )

      assert {:error, {:invalid_connection, "password authentication failed"}} =
               Metabase.setup(@options)

      requests = requests()

      assert [%{"details" => %{"engine" => "postgres", "details" => details}}] =
               bodies(requests, "POST", "/api/database/validate")

      assert %{"user" => "reports_reader", "password" => "reader-secret"} = details

      writes = for %{method: method, path: path} <- requests, method in ~w[POST PUT], do: path
      assert writes == ["/api/session", "/api/database/validate"]
    end

    test "adds the reporting database, limited to the reporting schema, and syncs it" do
      stub_metabase()

      {:ok, _dashboard} = Metabase.setup(@options)

      requests = requests()

      assert [%{"name" => "LetItBid reporting", "engine" => "postgres", "details" => details}] =
               bodies(requests, "POST", "/api/database")

      assert %{
               "host" => "host.docker.internal",
               "port" => 5432,
               "dbname" => "let_it_bid_dev",
               "user" => "reports_reader",
               "password" => "reader-secret",
               "schema-filters-type" => "inclusion",
               "schema-filters-patterns" => "reporting"
             } = details

      assert [nil] = bodies(requests, "POST", "/api/database/7/sync_schema")
    end

    test "updates the reporting database when it's already there" do
      stub_metabase(
        databases: [
          %{"id" => 1, "name" => "Sample Database"},
          %{"id" => 3, "name" => "LetItBid reporting"}
        ]
      )

      {:ok, _dashboard} = Metabase.setup(@options)

      requests = requests()

      assert [%{"name" => "LetItBid reporting"}] = bodies(requests, "PUT", "/api/database/3")
      assert bodies(requests, "POST", "/api/database") == []
      assert [nil] = bodies(requests, "POST", "/api/database/3/sync_schema")
    end
  end

  describe "setup/1 cards" do
    test "creates a native-SQL card for each chart, in chart order" do
      stub_metabase()

      {:ok, _dashboard} = Metabase.setup(@options)

      posted = bodies(requests(), "POST", "/api/card")
      names = Enum.map(posted, & &1["name"])

      assert names == chart_names()

      gmv_card = Enum.find(posted, &(&1["name"] == "GMV"))
      gmv_chart = Enum.find(Chart.all(), &(&1.name == "GMV"))

      assert %{
               "type" => "question",
               "display" => "scalar",
               "dataset_query" => %{
                 "database" => 7,
                 "type" => "native",
                 "native" => %{"query" => query}
               }
             } = gmv_card

      assert query == gmv_chart.query
    end

    test "updates the card with a chart's exact name and leaves other cards alone" do
      stub_metabase(
        cards: [
          %{"id" => 1, "name" => "Orders"},
          %{"id" => 50, "name" => "GMV"},
          %{"id" => 51, "name" => "GMV (old)"}
        ]
      )

      {:ok, _dashboard} = Metabase.setup(@options)

      requests = requests()

      posted_names =
        requests
        |> bodies("POST", "/api/card")
        |> Enum.map(& &1["name"])

      assert [%{"name" => "GMV"}] = bodies(requests, "PUT", "/api/card/50")
      assert posted_names == List.delete(chart_names(), "GMV")
      assert bodies(requests, "PUT", "/api/card/1") == []
      assert bodies(requests, "PUT", "/api/card/51") == []
    end
  end

  describe "setup/1 dashboard" do
    test "creates the dashboard and returns its URL" do
      stub_metabase()

      assert {:ok, %{dashboard_url: "http://metabase.test/dashboard/9"}} =
               Metabase.setup(@options)

      requests = requests()

      assert [%{"name" => "LetItBid"}] = bodies(requests, "POST", "/api/dashboard")
      assert [%{"dashcards" => dashcards}] = bodies(requests, "PUT", "/api/dashboard/9")
      assert length(dashcards) == length(chart_names())
    end

    test "puts the number tiles three to a row, small, and the charts two to a row" do
      stub_metabase()

      {:ok, _dashboard} = Metabase.setup(@options)

      assert [%{"dashcards" => dashcards}] = bodies(requests(), "PUT", "/api/dashboard/9")

      layout =
        Enum.map(dashcards, fn card ->
          {card["id"], card["card_id"], card["row"], card["col"], card["size_x"], card["size_y"]}
        end)

      # Charts 1-3 are scalars; the rest are charts and a table.
      assert [
               {-1, 100, 0, 0, 8, 3},
               {-2, 101, 0, 8, 8, 3},
               {-3, 102, 0, 16, 8, 3},
               {-4, 103, 3, 0, 12, 6},
               {-5, 104, 3, 12, 12, 6},
               {-6, 105, 9, 0, 12, 6}
               | _rest
             ] = layout
    end

    test "reuses the dashboard when it's already there" do
      stub_metabase(
        dashboards: [
          %{"id" => 1, "name" => "E-commerce Insights"},
          %{"id" => 4, "name" => "LetItBid"}
        ]
      )

      assert {:ok, %{dashboard_url: "http://metabase.test/dashboard/4"}} =
               Metabase.setup(@options)

      requests = requests()

      assert bodies(requests, "POST", "/api/dashboard") == []
      assert [%{"dashcards" => _dashcards}] = bodies(requests, "PUT", "/api/dashboard/4")
    end
  end

  describe "setup/1 failures" do
    test "gives up when Metabase never reports healthy" do
      stub_metabase(health: "initializing")

      assert {:error, :not_ready} = Metabase.setup(@options)

      health_checks = bodies(requests(), "GET", "/api/health")
      assert length(health_checks) == 2
    end

    test "returns the method, path and status of a failed call" do
      stub_metabase(fail: {"GET", "/api/card"})

      assert {:error, {:http, :get, "/api/card", 500}} = Metabase.setup(@options)
    end

    test "returns the transport error when Metabase can't be reached" do
      stub_metabase(transport_error: {"GET", "/api/session/properties"})

      assert {:error, {:transport, %TransportError{reason: :econnrefused}}} =
               Metabase.setup(@options)
    end
  end

  describe "error_message/1" do
    test "says Metabase didn't start, and how to start it" do
      message = Metabase.error_message(:not_ready)

      assert message =~ "didn't start"
      assert message =~ "docker compose up -d metabase"
    end

    test "passes on why Metabase can't connect as the reader" do
      assert Metabase.error_message({:invalid_connection, "password authentication failed"}) ==
               "Metabase can't connect to Postgres as the reporting user: " <>
                 "password authentication failed"
    end

    test "names the failed call and its status" do
      assert Metabase.error_message({:http, :put, "/api/card/50", 403}) ==
               "Metabase answered PUT /api/card/50 with status 403"
    end

    test "says Metabase can't be reached, and why" do
      error = %TransportError{reason: :econnrefused}

      assert Metabase.error_message({:transport, error}) ==
               "Can't reach Metabase: connection refused"
    end
  end

  # A fake Metabase behind Test. It sends the test each request it gets
  # and answers like the real API (v0.64.8); a call it doesn't know crashes.
  defp stub_metabase(overrides \\ []) do
    test = self()

    metabase =
      @fresh_install
      |> Keyword.merge(overrides)
      |> Map.new()

    Test.stub(Metabase, fn conn ->
      {:ok, raw_body, conn} = Conn.read_body(conn)

      request = %{
        method: conn.method,
        path: conn.request_path,
        session: Conn.get_req_header(conn, "x-metabase-session"),
        body: decode(raw_body)
      }

      send(test, {:request, request})
      respond(conn, request, metabase)
    end)
  end

  defp respond(conn, %{method: method, path: path}, %{fail: {method, path}}),
    do: Conn.send_resp(conn, 500, "Internal error")

  defp respond(conn, %{method: method, path: path}, %{transport_error: {method, path}}),
    do: Test.transport_error(conn, :econnrefused)

  defp respond(conn, %{path: "/api/health"}, %{health: "ok"}),
    do: Test.json(conn, %{"status" => "ok"})

  defp respond(conn, %{path: "/api/health"}, %{health: status}) do
    conn
    |> Conn.put_status(503)
    |> Test.json(%{"status" => status})
  end

  defp respond(conn, %{method: "GET", path: "/api/session/properties"}, %{setup_done: false}),
    do: Test.json(conn, %{"has-user-setup" => false, "setup-token" => "setup-token"})

  defp respond(conn, %{method: "GET", path: "/api/session/properties"}, %{setup_done: true}),
    do: Test.json(conn, %{"has-user-setup" => true, "setup-token" => nil})

  defp respond(conn, %{method: "POST", path: path}, _metabase)
       when path in ["/api/setup", "/api/session"],
       do: Test.json(conn, %{"id" => "session-id"})

  defp respond(conn, %{method: "POST", path: "/api/database/validate"}, %{validate: validate}),
    do: Test.json(conn, validate)

  defp respond(conn, %{method: "GET", path: "/api/database"}, %{databases: databases}),
    do: Test.json(conn, %{"data" => databases, "total" => length(databases)})

  defp respond(conn, %{method: "POST", path: "/api/database"}, _metabase),
    do: Test.json(conn, %{"id" => 7})

  defp respond(conn, %{method: "POST", path: "/api/database/" <> _id_and_sync}, _metabase),
    do: Test.json(conn, %{"status" => "ok"})

  defp respond(conn, %{method: "GET", path: "/api/card"}, %{cards: cards}),
    do: Test.json(conn, cards)

  defp respond(conn, %{method: "POST", path: "/api/card", body: %{"name" => name}}, _metabase),
    do: Test.json(conn, %{"id" => card_id(name)})

  defp respond(conn, %{method: "GET", path: "/api/dashboard"}, %{dashboards: dashboards}),
    do: Test.json(conn, dashboards)

  defp respond(conn, %{method: "POST", path: "/api/dashboard"}, _metabase),
    do: Test.json(conn, %{"id" => 9})

  defp respond(conn, %{method: "PUT", path: "/api/" <> collection_and_id}, _metabase) do
    [_collection, id] = String.split(collection_and_id, "/")
    Test.json(conn, %{"id" => String.to_integer(id)})
  end

  # A new card's id: 100 plus the chart's position, so layouts are predictable.
  defp card_id(name) do
    index = Enum.find_index(chart_names(), &(&1 == name))
    100 + index
  end

  defp decode(""), do: nil
  defp decode(raw_body), do: JSON.decode!(raw_body)

  defp chart_names, do: Enum.map(Chart.all(), & &1.name)

  # Every request the fake Metabase got, oldest first.
  defp requests(received \\ []) do
    receive do
      {:request, request} -> requests([request | received])
    after
      0 -> Enum.reverse(received)
    end
  end

  defp bodies(requests, method, path),
    do: for(%{method: ^method, path: ^path, body: body} <- requests, do: body)
end
