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
  def create(reservation_id:, guest:, now: Time.now)
    write do
      existing = @bookings.values.find { _1.reservation_id == reservation_id }
      if existing
        [ existing, false ]
      else
        code = new_code
        @bookings[code] = Booking.new(code:, reservation_id:, guest:, created_at: now,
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

  def due(now: Time.now)
    read { @bookings.values.select { _1.due?(now) } }
  end

  def record_attempt(code, attempts:, next_attempt_at:)
    write do
      booking = @bookings[code]
      @bookings[code] = booking.with(attempts:, next_attempt_at:) if booking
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
