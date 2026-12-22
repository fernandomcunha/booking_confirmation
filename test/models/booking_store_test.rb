require "test_helper"

class BookingStoreTest < ActiveSupport::TestCase
  def create(id) = @store.create(reservation_id: id, guest: "Ana", contact: SMS).value!.first

  test "codes are 5 chars, letters and numbers" do
    assert_match(/\A[a-z0-9]{5}\z/, create("R1").code)
  end

  test "codes are unique even when created concurrently" do
    codes = 200.times.map { |i| Thread.new { create("R#{i}").code } }.map(&:value)
    assert_equal 200, codes.uniq.size
  end

  test "same reservation returns the same booking instead of a second code" do
    first = create("R1")
    booking, created = @store.create(reservation_id: "R1", guest: "Ana", contact: EMAIL).value!
    assert_not created
    assert_equal first.code, booking.code
    assert_equal SMS, booking.contact # a repeated POST does not change the contact: only PATCH does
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

  test "changing the contact before the ack resets the retries and makes the booking due now" do
    code = create("R1").code
    @store.record_attempt(code, contact: SMS, attempts: 3, next_attempt_at: Time.now + 60).value!
    changed = @store.change_contact("R1", EMAIL).value!
    assert_equal EMAIL, changed.contact
    assert_equal 0, changed.attempts
    assert_equal [ code ], @store.due.value!.map(&:code)
  end

  test "changing to the same contact changes nothing" do
    code = create("R1").code
    later = Time.now + 60
    @store.record_attempt(code, contact: SMS, attempts: 3, next_attempt_at: later).value!
    booking = @store.change_contact("R1", SMS).value!
    assert_equal 3, booking.attempts
    assert_equal later, booking.next_attempt_at
    assert_empty @store.due.value!
  end

  test "the contact cannot change after the ack" do
    code = create("R1").code
    @store.ack(code).value!
    assert_equal SMS, @store.change_contact("R1", EMAIL).value!.contact
    assert_nil @store.change_contact("unknown", EMAIL).value!
  end

  test "the contact survives a restart" do
    code = create("R1").code
    @store.change_contact("R1", EMAIL).value!
    reloaded = BookingStore.new(File.join(@dir, "bookings.json"))
    assert_equal EMAIL, reloaded.find(code).value!.contact
  end

  test "an attempt for an old contact is dropped" do
    code = create("R1").code
    @store.change_contact("R1", EMAIL).value!
    @store.record_attempt(code, contact: SMS, attempts: 1, next_attempt_at: Time.now + 60).value!
    assert_equal 0, @store.find(code).value!.attempts
    assert_equal [ code ], @store.due.value!.map(&:code)
  end

  test "a failed file write is rolled back so memory matches disk" do
    broken = BookingStore.new(File.join(@dir, "missing", "bookings.json"))
    assert_raises(Errno::ENOENT) { broken.create(reservation_id: "R1", guest: "Ana", contact: SMS).value! }
    assert_empty broken.due.value!
  end
end
