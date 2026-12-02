defmodule LetItBid.Reports.DailyServerStarts do
  @moduledoc """
  One UTC day of auction server starts, as the `reporting.server_starts_daily`
  view reports it, for open and closed auctions alike. A restart is any start
  after an auction's first: a crash or an app reboot. Read-only.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{
          day: Date.t(),
          starts: pos_integer(),
          restarts: non_neg_integer()
        }

  @primary_key false
  @schema_prefix "reporting"

  schema "server_starts_daily" do
    field :day, :date
    field :starts, :integer
    field :restarts, :integer
  end
end
