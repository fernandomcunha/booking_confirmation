require "concurrent"

# Bookings kept in memory and saved to a JSON file. Every read and write returns a
# future (call .value!). The lock lets only one thread use the bookings at a time,
# so two requests can never get the same code.
class BookingStore
  CODE_CHARS = [ *"a".."z", *"0".."9" ].freeze

  def initialize(path)
    @path = path
    @lock = Mutex.new
    @bookings = File.exist?(path) ? load_bookings : {}
  end

  # The same reservationId always returns the same booking. Resolves to [booking, created?].
  def create(reservation_id:, guest:, contact:, now: Time.now)
    write do
      existing = by_reservation(reservation_id)
      if existing
        [ existing, false ]
      else
        code = new_code
        @bookings[code] = Booking.new(code:, reservation_id:, guest:, contact:, created_at: now,
                                      attempts: 0, next_attempt_at: now, acked_at: nil)
        [ @bookings[code], true ]
      end
    end
  end

  def find(code)
    read { @bookings[code] }
  end

  def ack(code, now: Time.now)
    write do
      booking = @bookings[code]
      @bookings[code] = booking.with(acked_at: now) if booking && !booking.acknowledged?
      @bookings[code]
    end
  end

  # Before the ack, the code goes to the new contact only, and it is sent right away.
  # After the ack nothing changes. Resolves to the booking (nil if unknown).
  def change_contact(reservation_id, contact, now: Time.now)
    write do
      booking = by_reservation(reservation_id)
      if booking && !booking.acknowledged? && booking.contact != contact
        booking = @bookings[booking.code] = booking.with(contact:, attempts: 0, next_attempt_at: now)
      end
      booking
    end
  end

  def due(now: Time.now)
    read { @bookings.values.select { _1.due?(now) } }
  end

  # `contact` is who the code was sent to. If the guest changed contact during the
  # send, the new contact is already due, so this old result is dropped.
  def record_attempt(code, contact:, attempts:, next_attempt_at:)
    write do
      booking = @bookings[code]
      @bookings[code] = booking.with(attempts:, next_attempt_at:) if booking&.contact == contact
    end
  end

  private

  def read(&block)
    Concurrent::Promises.future { @lock.synchronize(&block) }
  end

  # Saves to the file only if something changed. If saving fails, the change in memory
  # is undone, so memory and file always match.
  def write(&block)
    Concurrent::Promises.future do
      @lock.synchronize do
        snapshot = @bookings.dup
        block.call.tap { persist unless @bookings == snapshot }
      rescue
        @bookings = snapshot
        raise
      end
    end
  end

  def by_reservation(reservation_id) = @bookings.values.find { _1.reservation_id == reservation_id }

  def new_code
    loop do
      code = Array.new(5) { CODE_CHARS.sample(random: SecureRandom) }.join
      return code unless @bookings.key?(code)
    end
  end

  def load_bookings
    JSON.parse(File.read(@path), symbolize_names: true).to_h { |hash| Booking.from_json(hash).then { [ _1.code, _1 ] } }
  end

  def persist
    File.write("#{@path}.tmp", JSON.generate(@bookings.values.map { _1.to_h.as_json }))
    File.rename("#{@path}.tmp", @path) # the rename replaces the file in one step, so it is never half-written
  end
end
