require "net/http"

# Delivers a confirmation by POSTing it to the guest's webhook URL (server config,
# never request data). Returns true only if the guest's device accepted it (2xx).
class WebhookChannel
  def initialize(url = ENV.fetch("GUEST_WEBHOOK_URL", "http://localhost:#{ENV.fetch("PORT", 3000)}/fake_guest/inbox"))
    @uri = URI(url)
  end

  def call(booking)
    payload = { confirmationCode: booking.code, reservationId: booking.reservation_id }
    Net::HTTP.start(@uri.host, @uri.port, use_ssl: @uri.scheme == "https", open_timeout: 2, read_timeout: 2) do |http|
      http.post(@uri.request_uri, payload.to_json, "Content-Type" => "application/json").is_a?(Net::HTTPSuccess)
    end
  rescue SystemCallError, Net::OpenTimeout, Net::ReadTimeout, SocketError
    false
  end
end
