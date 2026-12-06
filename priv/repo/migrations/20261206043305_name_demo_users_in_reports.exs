defmodule LetItBid.Repo.Migrations.NameDemoUsersInReports do
  use Ecto.Migration

  # Demo users now have fun names (users.demo_name), shown as
  # "Teal Otter (demo)", the same rule as LetItBid.Demo.display_name/1.
  # The placeholder that takes over deleted demo users' bids is
  # "Former demo user"; demo users created before names existed stay
  # "Demo user". Rolling back restores the previous definition.
  def change do
    execute users_view("""
            WHEN u.email = 'former-demo@letitbid.invalid' THEN 'Former demo user'
                     WHEN u.demo AND u.demo_name IS NOT NULL THEN u.demo_name || ' (demo)'
                     WHEN u.demo THEN 'Demo user'
            """),
            users_view("""
            WHEN u.demo THEN 'Demo user'
            """)
  end

  defp users_view(demo_names) do
    """
    CREATE OR REPLACE VIEW reporting.users AS
    SELECT u.id,
           CASE
             WHEN u.email = 'house@letitbid.invalid' THEN 'LetItBid House'
             WHEN u.email = 'archive@letitbid.invalid' THEN 'LetItBid House (archive)'
             WHEN u.email IN ('vinyl.vault@letitbid.invalid',
                              'mint.condition@letitbid.invalid',
                              'shelf.hunter@letitbid.invalid')
               THEN split_part(u.email, '@', 1) || ' (bot)'
             #{demo_names}
             ELSE split_part(u.email, '@', 1)
           END AS name,
           CASE
             WHEN u.email IN ('house@letitbid.invalid', 'archive@letitbid.invalid')
               THEN 'house'
             WHEN u.email IN ('vinyl.vault@letitbid.invalid',
                              'mint.condition@letitbid.invalid',
                              'shelf.hunter@letitbid.invalid')
               THEN 'house_bot'
             WHEN u.demo THEN 'demo'
             ELSE 'real'
           END AS kind
    FROM public.users u
    """
  end
end
