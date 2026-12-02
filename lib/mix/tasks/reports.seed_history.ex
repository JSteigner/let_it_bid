defmodule Mix.Tasks.Reports.SeedHistory do
  @moduledoc """
  Seeds days of closed auctions, with their bids and events, so reports and
  the Metabase dashboard have history to show. See
  `LetItBid.Reports.History`. Running it again does nothing.

      mix reports.seed_history            # 90 days
      mix reports.seed_history --days 30
  """

  use Mix.Task

  alias LetItBid.Repo
  alias LetItBid.Reports.History

  @shortdoc "Seeds a history of closed auctions for reports"
  @requirements ["app.config"]

  # Starts only the Repo, not the whole app: a second app instance next to a
  # running dev server would restart its auction servers (and record those
  # starts) through its own Rehydrator.
  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: [days: :integer])
    {:ok, result, _started} = Ecto.Migrator.with_repo(Repo, fn _repo -> History.seed(opts) end)
    report(result)
  end

  defp report({:ok, %{auctions: auctions, bids: bids}}),
    do: Mix.shell().info("Seeded #{auctions} closed auctions with #{bids} bids.")

  defp report({:error, :already_seeded}),
    do: Mix.shell().info("The archive already has auctions; nothing to seed.")
end
