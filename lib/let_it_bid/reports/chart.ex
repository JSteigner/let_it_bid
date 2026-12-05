defmodule LetItBid.Reports.Chart do
  @moduledoc """
  One chart on the Metabase dashboard: a name, a display type and a SQL
  query over the `reporting` views, read from a file in
  `priv/reports/metabase`. Each file starts with a two-line header:

      -- name: Weekly GMV
      -- display: bar
      SELECT week, gmv_cents / 100.0 AS gmv FROM reporting.weekly_sales

  The files are read in file-name order, which is the dashboard's order.
  """

  @displays ~w[scalar bar line pie table]a

  @enforce_keys [:name, :display, :query]
  defstruct @enforce_keys

  @type display :: :scalar | :bar | :line | :pie | :table
  @type t :: %__MODULE__{name: String.t(), display: display(), query: String.t()}

  @type parse_error :: :missing_name | :missing_display | {:unknown_display, String.t()}

  @doc """
  Every chart, read from `priv/reports/metabase/*.sql` in file-name order.
  Raises, naming the file, if one doesn't parse: a broken chart file is a bug.
  """
  @spec all() :: [t()]
  def all do
    :let_it_bid
    |> Application.app_dir("priv/reports/metabase/*.sql")
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.map(&parse_file!/1)
  end

  @doc """
  Parses one chart file's contents: the `-- name:` and `-- display:` header
  lines, then the query.
  """
  @spec parse(String.t()) :: {:ok, t()} | {:error, parse_error()}
  def parse(contents) do
    [name_line, display_line, query] =
      contents
      |> String.split("\n", parts: 3)
      |> Enum.concat(["", ""])
      |> Enum.take(3)

    with {:ok, name} <- header(name_line, "name", :missing_name),
         {:ok, display_text} <- header(display_line, "display", :missing_display),
         {:ok, display} <- display(display_text) do
      {:ok, %__MODULE__{name: name, display: display, query: String.trim(query)}}
    end
  end

  defp parse_file!(path) do
    path
    |> File.read!()
    |> parse()
    |> case do
      {:ok, chart} -> chart
      {:error, reason} -> raise ArgumentError, "#{path}: #{inspect(reason)}"
    end
  end

  defp header(line, key, error) do
    case Regex.run(~r/^--\s*#{key}:\s*(.+?)\s*$/, line) do
      [_line, value] -> {:ok, value}
      nil -> {:error, error}
    end
  end

  defp display(text) do
    case Enum.find(@displays, &(Atom.to_string(&1) == text)) do
      nil -> {:error, {:unknown_display, text}}
      display -> {:ok, display}
    end
  end
end
