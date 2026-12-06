defmodule LetItBid.Repo.Migrations.AddDemoNameToUsers do
  use Ecto.Migration

  # A fun name such as "Teal Otter", set when a demo user is created, so
  # several demo users can be told apart. Nullable: real users have none, and
  # neither do demo users created before this column existed.
  def change do
    alter table(:users) do
      add :demo_name, :string
    end
  end
end
