require "test_helper"

class DeliveryWorkerTest < ActiveSupport::TestCase
  setup do
    @sent = []
    @online = false
    channel = ->(booking) { @sent << booking.code; @online }
    @worker = DeliveryWorker.new(store: @store, channel:)
    @code = @store.create(reservation_id: "R1", guest: "Ana", contact: SMS).value!.first.code
    @t0 = Time.now
  end

  test "keeps retrying with backoff while the guest is unreachable" do
    @worker.tick(@t0)
    @worker.tick(@t0 + 0.5) # too early: first backoff is 1s
    @worker.tick(@t0 + 1.5)
    @worker.tick(@t0 + 2.0) # too early: second backoff is 2s
    @worker.tick(@t0 + 4.0)
    assert_equal 3, @sent.size
  end

  test "backoff is capped but retries never stop" do
    now = @t0
    20.times { @worker.tick(now += DeliveryWorker::MAX_BACKOFF + 1) }
    assert_equal 20, @sent.size
  end

  test "retries even after the guest accepted, until the ack arrives" do
    @online = true
    @worker.tick(@t0)
    @worker.tick(@t0 + 1.5)
    assert_equal 2, @sent.size
  end

  test "stops once acknowledged" do
    @worker.tick(@t0)
    @store.ack(@code).value!
    @worker.tick(@t0 + 100)
    assert_equal 1, @sent.size
  end

  test "a raising channel still backs off and does not block other bookings" do
    other = @store.create(reservation_id: "R2", guest: "Bia", contact: EMAIL).value!.first.code
    calls = Hash.new(0)
    worker = DeliveryWorker.new(store: @store, channel: lambda { |b|
      calls[b.code] += 1
      raise URI::InvalidURIError, "boom" if b.code == @code
      true
    })
    worker.tick(@t0)
    worker.tick(@t0 + 0.5) # still inside the first backoff
    assert_equal 1, calls[@code]
    assert_equal 1, calls[other]
    assert_equal 1, @store.find(@code).value!.attempts
  end

  test "after a contact change the code goes to the new contact only" do
    to = []
    worker = DeliveryWorker.new(store: @store, channel: ->(b) { to << b.contact; true })
    worker.tick(@t0)
    @store.change_contact("R1", EMAIL, now: @t0 + 0.1).value!
    worker.tick(@t0 + 0.2) # sent at once, not after the old backoff
    worker.tick(@t0 + 5)
    worker.tick(@t0 + 20)
    assert_equal [ SMS, EMAIL, EMAIL, EMAIL ], to
    assert_equal 3, @store.find(@code).value!.attempts
  end

  test "a send that ends after a contact change is dropped, and the new contact is sent next" do
    to = []
    worker = DeliveryWorker.new(store: @store, channel: lambda { |b|
      to << b.contact
      # the guest changes contact while the sms is being sent
      @store.change_contact("R1", EMAIL, now: @t0).value! if b.contact == SMS
      true
    })
    worker.tick(@t0)
    worker.tick(@t0 + 0.1)
    assert_equal [ SMS, EMAIL ], to
  end

  test "a booking acked while the worker is busy is not sent" do
    other = @store.create(reservation_id: "R2", guest: "Bia", contact: EMAIL).value!.first.code
    sent = []
    worker = DeliveryWorker.new(store: @store, channel: lambda { |b|
      sent << b.code
      @store.ack(other).value! # the second booking is acked while the first one is being sent
      true
    })
    worker.tick(@t0)
    assert_equal [ @code ], sent
  end

  test "the background loop sends a new booking right after wake" do
    worker = DeliveryWorker.new(store: @store, channel: ->(b) { @sent << b.code; true })
    worker.start
    wait_until { @sent.any? } # first round done: the loop is now sleeping
    other = @store.create(reservation_id: "R2", guest: "Bia", contact: EMAIL).value!.first.code
    worker.wake
    wait_until(0.5) { @sent.include?(other) } # faster than the 1s sleep, so wake did the work
    assert_includes @sent, other
    [ @code, other ].each { @store.ack(_1).value! }
  end

  private

  def wait_until(seconds = 3)
    deadline = Time.now + seconds
    sleep 0.01 until yield || Time.now > deadline
  end
end
