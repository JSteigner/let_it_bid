defmodule LetItBid.Repo.Migrations.CreateAuctionEvents do
  use Ecto.Migration

  def change do
    create table(:auction_events) do
      add :auction_id, references(:auctions, on_delete: :delete_all), null: false
      add :type, :string, null: false
      add :data, :map, null: false, default: %{}

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    # Covers the foreign key and the per-auction timeline, oldest first.
    create index(:auction_events, [:auction_id, :inserted_at])
  end
end
