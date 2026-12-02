defmodule LetItBidWeb.FormatTest do
  use ExUnit.Case, async: true

  alias LetItBidWeb.Format

  describe "money/1" do
    test "formats cents as dollars with two decimals" do
      assert Format.money(1_250) == "$12.50"
      assert Format.money(100) == "$1.00"
    end

    test "pads amounts under a dollar" do
      assert Format.money(0) == "$0.00"
      assert Format.money(5) == "$0.05"
      assert Format.money(50) == "$0.50"
    end

    test "adds thousands separators" do
      assert Format.money(100_000) == "$1,000.00"
      assert Format.money(123_456_789) == "$1,234,567.89"
    end
  end

  describe "percent/1" do
    test "formats a fraction as a percentage with one decimal" do
      assert Format.percent(Decimal.new("0.8462")) == "84.6%"
      assert Format.percent(Decimal.new("0.5")) == "50.0%"
      assert Format.percent(Decimal.new("1")) == "100.0%"
      assert Format.percent(Decimal.new("0")) == "0.0%"
    end

    test "rounds half up" do
      assert Format.percent(Decimal.new("0.12345")) == "12.3%"
      assert Format.percent(Decimal.new("0.12350")) == "12.4%"
    end

    test "shows a dash when there's no value" do
      assert Format.percent(nil) == "—"
    end
  end

  describe "multiple/1" do
    test "formats a ratio with two decimals and a times sign" do
      assert Format.multiple(Decimal.new("1.46")) == "1.46×"
      assert Format.multiple(Decimal.new("3")) == "3.00×"
      assert Format.multiple(Decimal.new("1.755")) == "1.76×"
    end

    test "shows a dash when there's no value" do
      assert Format.multiple(nil) == "—"
    end
  end
end
