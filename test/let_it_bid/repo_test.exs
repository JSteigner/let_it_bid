defmodule LetItBid.RepoTest do
  use LetItBid.DataCase, async: true

  import ExUnit.CaptureLog

  describe "wait_until_ready/1" do
    test "returns :ok when the database answers" do
      assert Repo.wait_until_ready(attempts: 1) == :ok
    end

    test "keeps asking until the database answers" do
      check = flaky_database_check(2)

      {result, _log} = with_log(fn -> Repo.wait_until_ready(check: check, interval_ms: 0) end)

      assert result == :ok
      assert_received {:database_check, 1}
      assert_received {:database_check, 2}
      assert_received {:database_check, 3}
      refute_received {:database_check, 4}
    end

    test "logs a warning for each failed attempt" do
      check = flaky_database_check(2)

      log =
        capture_log(fn ->
          :ok = Repo.wait_until_ready(check: check, interval_ms: 0, attempts: 5)
        end)

      assert log =~ "Waiting for the database (attempt 1 of 5)"
      assert log =~ "Waiting for the database (attempt 2 of 5)"
      refute log =~ "attempt 3 of 5"
    end

    test "raises once every attempt has failed" do
      check = flaky_database_check(3)

      capture_log(fn ->
        assert_raise RuntimeError, ~r/database isn't answering after 3 attempts/, fn ->
          Repo.wait_until_ready(check: check, interval_ms: 0, attempts: 3)
        end
      end)

      assert_received {:database_check, 3}
      refute_received {:database_check, 4}
    end
  end

  describe "wait_at_boot/1" do
    test "returns :ignore once the database answers" do
      check = flaky_database_check(2)

      {result, _log} = with_log(fn -> Repo.wait_at_boot(check: check, interval_ms: 0) end)

      assert result == :ignore
      assert_received {:database_check, 3}
      refute_received {:database_check, 4}
    end

    test "raises when the database never answers" do
      check = flaky_database_check(2)

      capture_log(fn ->
        assert_raise RuntimeError, ~r/database isn't answering after 2 attempts/, fn ->
          Repo.wait_at_boot(check: check, interval_ms: 0, attempts: 2)
        end
      end)
    end
  end
end
