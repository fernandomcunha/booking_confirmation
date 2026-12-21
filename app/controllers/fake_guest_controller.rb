require "net/http"

# Simulates the guest's phone: a webhook receiver that is randomly offline,
# ignores codes it already has (so the guest never sees one twice) and acks back.
class FakeGuestController < ApplicationController
  RECEIVED = Set.new
  LOCK = Mutex.new

  def inbox
    return head :service_unavailable if rand < ENV.fetch("FAKE_GUEST_OFFLINE_RATE", "0.5").to_f

    code = params.require(:confirmationCode)
    first_time = LOCK.synchronize { RECEIVED.add?(code) }
    Rails.logger.info("[guest] #{first_time ? "received" : "ignored duplicate"} #{code}")

    ack_url = URI("http://localhost:#{ENV.fetch("PORT", 3000)}/bookings/#{ERB::Util.url_encode(code)}/ack")
    Thread.new { Net::HTTP.post(ack_url, "") rescue nil } # ack after replying, like a real device
    head :ok
  end
end
