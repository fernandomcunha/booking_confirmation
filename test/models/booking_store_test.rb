require "test_helper"

class BookingStoreTest < ActiveSupport::TestCase
  def create(id) = @store.create(reservation_id: id, guest: "ana@example.com").value!.first

  test "codes are 5 chars, letters and numbers" do
    assert_match(/\A[a-z0-9]{5}\z/, create("R1").code)
  end

  test "codes are unique even when created concurrently" do
    codes = 200.times.map { |i| Thread.new { create("R#{i}").code } }.map(&:value)
    assert_equal 200, codes.uniq.size
  end

  test "same reservation returns the same booking instead of a second code" do
    first = create("R1")
    booking, created = @store.create(reservation_id: "R1", guest: "ana@example.com").value!
    assert_not created
    assert_equal first.code, booking.code
  end

  test "survives a restart" do
    code = create("R1").code
    reloaded = BookingStore.new(File.join(@dir, "bookings.json"))
    assert_equal "R1", reloaded.find(code).value!.reservation_id
  end

  test "ack is idempotent and removes the booking from the due list" do
    code = create("R1").code
    assert_equal [ code ], @store.due.value!.map(&:code)
    first = @store.ack(code).value!.acked_at
    assert_equal first, @store.ack(code, now: Time.now + 60).value!.acked_at
    assert_empty @store.due.value!
  end

  test "a failed file write is rolled back so memory matches disk" do
    broken = BookingStore.new(File.join(@dir, "missing", "bookings.json"))
    assert_raises(Errno::ENOENT) { broken.create(reservation_id: "R1", guest: "ana@example.com").value! }
    assert_empty broken.due.value!
  end
end
