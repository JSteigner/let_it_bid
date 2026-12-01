defmodule LetItBid.Repo.Migrations.AddConditionToAuctions do
  use Ecto.Migration

  # Nullable so auctions created before conditions existed stay valid.
  # The changeset requires a condition for every new auction.
  def change do
    alter table(:auctions) do
      add :condition, :string
    end
  end
end
