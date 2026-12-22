require "test_helper"

class BookingTest < ActiveSupport::TestCase
  test "mask keeps the last 4 digits of a phone number" do
    assert_equal "***0000", Booking.mask("+5511999990000")
  end

  test "mask keeps the first letter and the domain of an email" do
    assert_equal "a***@example.com", Booking.mask("ana@example.com")
  end

  test "mask does not fail on very short values" do
    assert_equal "***a", Booking.mask("a")
    assert_equal "***@example.com", Booking.mask("@example.com")
  end
end
