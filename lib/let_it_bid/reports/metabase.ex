defmodule LetItBid.Reports.Metabase do
  @moduledoc """
  Sets up the LetItBid dashboard in a running Metabase through its HTTP API.

  `setup/1` waits for Metabase to start, signs in (running the first-run
  setup on a fresh install), connects Metabase to Postgres as the read-only
  reporting role, creates one native-SQL card per `LetItBid.Reports.Chart`
  and lays them out on a "LetItBid" dashboard. Everything is found by exact
  name, so a second run updates the database, cards and layout instead of
  duplicating them.

  Nothing here logs a request or response body: the setup, session and
  validate calls carry passwords, and validate echoes the password back.
  """

  alias Req.Response

  alias LetItBid.Reports.Chart

  @default_url "http://localhost:3000"
  @default_wait [attempts: 30, interval_ms: 2_000]
  @database_name "LetItBid reporting"
  @dashboard_name "LetItBid"

  # The dashboard grid is 24 columns wide: three number tiles to a row, or
  # two charts.
  @grid_width 24
  @scalar_size {8, 3}
  @chart_size {12, 6}

  @type database_option ::
          {:host, String.t()}
          | {:port, pos_integer()}
          | {:dbname, String.t()}
          | {:user, String.t()}
          | {:password, String.t()}

  @type wait_option :: {:attempts, pos_integer()} | {:interval_ms, non_neg_integer()}

  @type option ::
          {:url, String.t()}
          | {:admin_email, String.t()}
          | {:admin_password, String.t()}
          | {:database, [database_option()]}
          | {:wait, [wait_option()]}

  @type reason ::
          :not_ready
          | {:invalid_connection, String.t()}
          | {:http, method :: atom(), path :: String.t(), status :: pos_integer()}
          | {:transport, Exception.t()}

  @doc """
  Sets up the dashboard and returns its URL.

  Options:
    * `:url`: Metabase's address, default `"http://localhost:3000"`
    * `:admin_email`, `:admin_password`: the Metabase admin, created on a
      fresh install
    * `:database`: how Metabase reaches Postgres as the reporting role
      (`:host`, `:port`, `:dbname`, `:user`, `:password`)
    * `:wait`: how long to wait for Metabase to start, default
      `[attempts: 30, interval_ms: 2_000]`

  Errors: `:not_ready` when Metabase never reports healthy,
  `{:invalid_connection, message}` when it can't connect as the role (and
  nothing has been created), `{:http, method, path, status}` for any other
  failed call and `{:transport, exception}` when Metabase can't be reached.
  """
  @spec setup([option()]) :: {:ok, %{dashboard_url: String.t()}} | {:error, reason()}
  def setup(options) do
    url = Keyword.get(options, :url, @default_url)
    wait = Keyword.get(options, :wait, @default_wait)
    details = database_details(options)
    req = new_req(url)

    with :ok <- wait_until_healthy(req, wait[:attempts], wait[:interval_ms]),
         {:ok, req} <- sign_in(req, options),
         :ok <- validate(req, details),
         {:ok, database_id} <- put_database(req, details),
         {:ok, cards} <- put_cards(req, database_id),
         {:ok, dashboard_id} <- put_dashboard(req, cards) do
      {:ok, %{dashboard_url: "#{url}/dashboard/#{dashboard_id}"}}
    end
  end

  @doc """
  Describes a `setup/1` error in a sentence, for people running the setup.
  """
  @spec error_message(reason()) :: String.t()
  def error_message(:not_ready),
    do: "Metabase didn't start in time. Start it with: docker compose up -d metabase"

  def error_message({:invalid_connection, message}),
    do: "Metabase can't connect to Postgres as the reporting user: #{message}"

  def error_message({:http, method, path, status}) do
    method_name =
      method
      |> Atom.to_string()
      |> String.upcase()

    "Metabase answered #{method_name} #{path} with status #{status}"
  end

  def error_message({:transport, exception}),
    do: "Can't reach Metabase: #{Exception.message(exception)}"

  defp new_req(url) do
    :let_it_bid
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:req_options, [])
    |> Keyword.merge(base_url: url, retry: false)
    |> Req.new()
  end

  defp database_details(options) do
    database = Keyword.fetch!(options, :database)

    %{
      host: Keyword.fetch!(database, :host),
      port: Keyword.fetch!(database, :port),
      dbname: Keyword.fetch!(database, :dbname),
      user: Keyword.fetch!(database, :user),
      password: Keyword.fetch!(database, :password),
      "schema-filters-type": "inclusion",
      "schema-filters-patterns": "reporting"
    }
  end

  # Metabase takes a minute or so to start; until then health fails or the
  # connection is refused.
  defp wait_until_healthy(_req, 0, _interval_ms), do: {:error, :not_ready}

  defp wait_until_healthy(req, attempts, interval_ms) do
    case request(req, :get, "/api/health") do
      {:ok, %{"status" => "ok"}} ->
        :ok

      _not_yet ->
        Process.sleep(interval_ms)
        wait_until_healthy(req, attempts - 1, interval_ms)
    end
  end

  defp sign_in(req, options) do
    with {:ok, properties} <- request(req, :get, "/api/session/properties"),
         {:ok, %{"id" => session}} <- create_session(req, properties, options) do
      {:ok, Req.merge(req, headers: [{"x-metabase-session", session}])}
    end
  end

  defp create_session(req, %{"has-user-setup" => false, "setup-token" => token}, options) do
    request(req, :post, "/api/setup", %{
      token: token,
      user: %{
        email: Keyword.fetch!(options, :admin_email),
        password: Keyword.fetch!(options, :admin_password),
        first_name: "LetItBid",
        last_name: "Admin",
        site_name: @dashboard_name
      },
      prefs: %{site_name: @dashboard_name, allow_tracking: false}
    })
  end

  defp create_session(req, _properties, options) do
    request(req, :post, "/api/session", %{
      username: Keyword.fetch!(options, :admin_email),
      password: Keyword.fetch!(options, :admin_password)
    })
  end

  # Adding a database doesn't check its credentials, so check them first.
  defp validate(req, details) do
    body = %{details: %{engine: "postgres", details: details}}

    case request(req, :post, "/api/database/validate", body) do
      {:ok, %{"valid" => true}} -> :ok
      {:ok, %{"valid" => false} = result} -> {:error, {:invalid_connection, result["message"]}}
      error -> error
    end
  end

  defp put_database(req, details) do
    database = %{name: @database_name, engine: "postgres", details: details}

    with {:ok, %{"data" => databases}} <- request(req, :get, "/api/database"),
         existing_id = find_id(databases, @database_name),
         {:ok, %{"id" => id}} <- save(req, "/api/database", existing_id, database),
         {:ok, _sync} <- request(req, :post, "/api/database/#{id}/sync_schema") do
      {:ok, id}
    end
  end

  # Returns each saved card's id and display, in chart order.
  defp put_cards(req, database_id) do
    put_card = &put_card(&1, &2, req, database_id)

    with {:ok, existing} <- request(req, :get, "/api/card"),
         {:ok, _existing, saved} <- Enum.reduce_while(Chart.all(), {:ok, existing, []}, put_card) do
      {:ok, Enum.reverse(saved)}
    end
  end

  defp put_card(chart, {:ok, existing, saved}, req, database_id) do
    existing
    |> find_id(chart.name)
    |> then(&save(req, "/api/card", &1, card(chart, database_id)))
    |> case do
      {:ok, %{"id" => id}} -> {:cont, {:ok, existing, [{id, chart.display} | saved]}}
      error -> {:halt, error}
    end
  end

  defp card(chart, database_id) do
    %{
      name: chart.name,
      type: "question",
      display: chart.display,
      visualization_settings: %{},
      dataset_query: %{database: database_id, type: "native", native: %{query: chart.query}}
    }
  end

  defp put_dashboard(req, cards) do
    dashcards = %{dashcards: layout(cards)}

    with {:ok, dashboards} <- request(req, :get, "/api/dashboard"),
         {:ok, id} <- dashboard_id(req, find_id(dashboards, @dashboard_name)),
         {:ok, _dashboard} <- request(req, :put, "/api/dashboard/#{id}", dashcards) do
      {:ok, id}
    end
  end

  defp dashboard_id(req, nil) do
    with {:ok, %{"id" => id}} <- request(req, :post, "/api/dashboard", %{name: @dashboard_name}) do
      {:ok, id}
    end
  end

  defp dashboard_id(_req, id), do: {:ok, id}

  # Cards fill each row left to right and wrap when the next one doesn't fit.
  # Negative ids tell Metabase these are new dashcards, so each run replaces
  # the layout instead of adding to it.
  defp layout(cards) do
    {dashcards, _cursor} =
      cards
      |> Enum.with_index(1)
      |> Enum.map_reduce({0, 0, 0}, &place_card/2)

    dashcards
  end

  defp place_card({{card_id, display}, number}, {row, col, row_height}) do
    {width, height} = card_size(display)
    {row, col, row_height} = next_slot(row, col, row_height, width)

    dashcard = %{
      id: -number,
      card_id: card_id,
      row: row,
      col: col,
      size_x: width,
      size_y: height
    }

    {dashcard, {row, col + width, max(row_height, height)}}
  end

  defp next_slot(row, col, row_height, width) when col + width > @grid_width,
    do: {row + row_height, 0, 0}

  defp next_slot(row, col, row_height, _width), do: {row, col, row_height}

  defp card_size(:scalar), do: @scalar_size
  defp card_size(_display), do: @chart_size

  defp save(req, collection, nil, body), do: request(req, :post, collection, body)
  defp save(req, collection, id, body), do: request(req, :put, "#{collection}/#{id}", body)

  defp find_id(items, name) do
    Enum.find_value(items, fn
      %{"name" => ^name, "id" => id} -> id
      _other -> nil
    end)
  end

  # Errors keep the method, path and status, never a body: bodies can carry
  # passwords.
  defp request(req, method, path, body \\ nil) do
    options = [method: method, url: path] ++ json(body)

    case Req.request(req, options) do
      {:ok, %Response{status: status, body: body}} when status in 200..299 -> {:ok, body}
      {:ok, %Response{status: status}} -> {:error, {:http, method, path, status}}
      {:error, exception} -> {:error, {:transport, exception}}
    end
  end

  defp json(nil), do: []
  defp json(body), do: [json: body]
end
