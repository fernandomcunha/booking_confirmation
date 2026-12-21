# Delivers confirmations. Every second it looks for bookings the guest has not acked
# and sends them again. After each failure it waits longer (1s, 2s, 4s... up to 60s).
# It never gives up.
class DeliveryWorker
  MAX_BACKOFF = 60 # seconds: the ceiling for the wait between attempts
  WARN_AFTER = 10  # attempts: only logs, delivery never stops

  def initialize(store:, channel:)
    @store = store
    @channel = channel
    @wake = Queue.new
  end

  def start
    @thread ||= Thread.new do
      loop do
        tick
      rescue => e
        Rails.logger.error("[delivery] #{e.class}: #{e.message}")
      ensure
        @wake.pop(timeout: 1)
        @wake.clear
      end
    end
  end

  def wake = @wake << true

  def tick(now = Time.now)
    @store.due(now: now).value!.each do |booking|
      deliver(booking, now)
    rescue => e # one bad booking must not block the others
      Rails.logger.error("[delivery] #{booking.code} #{e.class}: #{e.message}")
    end
  end

  private

  def deliver(booking, now)
    attempts = booking.attempts + 1
    sent = begin
      @channel.call(booking)
    rescue => e # a failing channel counts as an unreachable guest: still back off and retry
      Rails.logger.error("[delivery] #{booking.code} channel error #{e.class}: #{e.message}")
      false
    end
    delay = [ 2**(attempts - 1), MAX_BACKOFF ].min
    @store.record_attempt(booking.code, attempts:, next_attempt_at: now + delay).value!
    Rails.logger.info("[delivery] #{booking.code} attempt #{attempts}: #{sent ? "sent, awaiting ack" : "guest unreachable"}")
    Rails.logger.warn("[delivery] #{booking.code} still unacknowledged after #{attempts} attempts") if attempts >= WARN_AFTER
  end
end
