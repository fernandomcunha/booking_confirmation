require "test_helper"
require "socket"

class WebhookChannelTest < ActiveSupport::TestCase
  setup do
    now = Time.now
    @booking = Booking.new(code: "ab12c", reservation_id: "R1", guest: "Ana", contact: SMS,
                           created_at: now, attempts: 0, next_attempt_at: now, acked_at: nil)
  end

  # A tiny local HTTP server that answers one request. Returns its port and a queue with the body it got.
  def serve_once(status)
    server = TCPServer.new("127.0.0.1", 0)
    bodies = Queue.new
    Thread.new do
      client = server.accept
      headers = +""
      headers << client.gets until headers.end_with?("\r\n\r\n")
      bodies << client.read(headers[/content-length: (\d+)/i, 1].to_i)
      client.write "HTTP/1.1 #{status}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
      client.close
    ensure
      server.close
    end
    [ server.addr[1], bodies ]
  end

  test "sends the confirmation as JSON and returns true when the guest accepts" do
    port, bodies = serve_once("200 OK")
    assert WebhookChannel.new("http://127.0.0.1:#{port}/inbox").call(@booking)
    assert_equal({ "confirmationCode" => "ab12c", "reservationId" => "R1", "channel" => "sms", "to" => SMS[:value] },
                 JSON.parse(bodies.pop(timeout: 2)))
  end

  test "returns false when the guest answers with an error" do
    port, = serve_once("503 Service Unavailable")
    assert_not WebhookChannel.new("http://127.0.0.1:#{port}/inbox").call(@booking)
  end

  test "returns false when nobody is listening" do
    closed_port = TCPServer.open("127.0.0.1", 0) { _1.addr[1] }
    assert_not WebhookChannel.new("http://127.0.0.1:#{closed_port}/inbox").call(@booking)
  end
end
