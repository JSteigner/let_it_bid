defmodule LetItBid.ClockTest do
  # Not async: freeze_clock/0 starts the named test clock, which every
  # LetItBid.Clock call in the test environment asks.
  use LetItBid.DataCase, async: false

  alias LetItBid.Clock

  describe "now/0" do
    test "follows real time when the clock isn't frozen" do
      before = DateTime.utc_now()
      now = Clock.now()

      assert DateTime.compare(now, before) != :lt
      assert DateTime.compare(now, DateTime.utc_now()) != :gt
    end

    test "holds still when frozen, and moves only when advanced" do
      freeze_clock()
      frozen = Clock.now()

      assert Clock.now() == frozen

      :ok = advance_clock(1_500)

      assert Clock.now() == DateTime.add(frozen, 1_500, :millisecond)
    end
  end

  describe "send_after/3" do
    test "fires once the frozen clock reaches its due time, not before" do
      freeze_clock()
      _timer = Clock.send_after(self(), :ding, 500)

      :ok = advance_clock(499)
      refute_received :ding

      :ok = advance_clock(1)
      assert_received :ding
    end

    test "fires due timers earliest first" do
      freeze_clock()
      _later = Clock.send_after(self(), :second, 200)
      _sooner = Clock.send_after(self(), :first, 100)

      :ok = advance_clock(300)

      assert received_messages() == [:first, :second]
    end

    test "fires a timer that is already due right away" do
      freeze_clock()
      _timer = Clock.send_after(self(), :now, 0)

      assert_received :now
    end
  end

  describe "cancel_timer/1" do
    test "a cancelled timer never fires" do
      freeze_clock()
      timer = Clock.send_after(self(), :cancelled, 100)

      :ok = Clock.cancel_timer(timer)
      :ok = advance_clock(200)

      refute_received :cancelled
    end

    test "also cancels a real timer set before the clock was frozen" do
      timer = Clock.send_after(self(), :early, 50)
      freeze_clock()

      :ok = Clock.cancel_timer(timer)

      refute_receive :early, 150
    end
  end

  # Every message already in the mailbox, oldest first.
  defp received_messages do
    receive do
      message -> [message | received_messages()]
    after
      0 -> []
    end
  end
end
