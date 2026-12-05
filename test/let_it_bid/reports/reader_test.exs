defmodule LetItBid.Reports.ReaderTest do
  # Roles are cluster-wide, so tests that create one don't run alongside
  # others. Role DDL is transactional: the sandbox rolls each one back.
  use LetItBid.DataCase, async: false

  alias LetItBid.Repo
  alias LetItBid.Reports.Reader

  @name "reports_reader_test"

  # Whether the database's access list names the role for CONNECT. PUBLIC
  # has CONNECT by default, so checking the privilege itself would pass even
  # without the grant.
  @connect_granted """
  SELECT EXISTS (
    SELECT 1
    FROM pg_database d
    CROSS JOIN LATERAL aclexplode(d.datacl) a
    JOIN pg_roles r ON r.oid = a.grantee
    WHERE d.datname = current_database()
      AND r.rolname = $1
      AND a.privilege_type = 'CONNECT'
  )
  """

  describe "ensure/2" do
    test "creates a role that can log in" do
      :ok = Reader.ensure(@name, "first-secret")

      assert %{rows: [[true]]} =
               Repo.query!("SELECT rolcanlogin FROM pg_roles WHERE rolname = $1", [@name])
    end

    test "grants CONNECT on the database to the role itself" do
      :ok = Reader.ensure(@name, "first-secret")

      assert %{rows: [[true]]} = Repo.query!(@connect_granted, [@name])
    end

    test "can read the reporting views" do
      :ok = Reader.ensure(@name, "first-secret")

      assert {:ok, _result} = as_role(@name, "SELECT count(*) FROM reporting.auctions")
    end

    test "can't read the app's own tables" do
      :ok = Reader.ensure(@name, "first-secret")

      assert {:error, %Postgrex.Error{postgres: %{code: :insufficient_privilege}}} =
               as_role(@name, "SELECT email FROM public.users")
    end

    test "can read reporting views added later" do
      :ok = Reader.ensure(@name, "first-secret")
      Repo.query!("CREATE VIEW reporting.reader_test_view AS SELECT 1 AS one")

      assert {:ok, %{rows: [[1]]}} = as_role(@name, "SELECT one FROM reporting.reader_test_view")
    end

    test "changes the password of a role that already exists" do
      :ok = Reader.ensure(@name, "first-secret")
      first_hash = password_hash(@name)

      :ok = Reader.ensure(@name, "second-secret")

      refute password_hash(@name) == first_hash
    end
  end

  # The role's stored password hash, or nil when there's no such role.
  defp password_hash(role) do
    case Repo.query!("SELECT rolpassword FROM pg_authid WHERE rolname = $1", [role]) do
      %{rows: [[hash]]} -> hash
      %{rows: []} -> nil
    end
  end
end
