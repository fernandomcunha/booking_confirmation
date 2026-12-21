require "test_helper"

class BookingsTest < ActionDispatch::IntegrationTest
  def post_booking(params = { reservationId: "R123", guest: "ana@example.com" })
    post "/bookings", params:, as: :json
  end

  test "POST creates a booking without leaking the code in the response" do
    post_booking
    assert_response :created
    assert_equal({ "reservationId" => "R123", "status" => "pending" }, response.parsed_body)
  end

  test "POST requires reservationId and guest" do
    post_booking(reservationId: "R123")
    assert_response :unprocessable_content
  end

  test "GET /:code resolves the booking, with delivery status" do
    post_booking
    code = @store.due.value!.first.code

    get "/#{code}"
    assert_response :ok
    assert_equal "R123", response.parsed_body["reservationId"]
    assert_equal "pending", response.parsed_body.dig("delivery", "status")

    post "/bookings/#{code}/ack"
    assert_response :no_content
    get "/#{code}"
    assert_equal "acknowledged", response.parsed_body.dig("delivery", "status")
  end

  test "GET unknown code is 404" do
    get "/zzzzz"
    assert_response :not_found
  end

  test "ack for unknown code is 404" do
    post "/bookings/zzzzz/ack"
    assert_response :not_found
  end

  test "fake guest is offline when the offline rate is 1" do
    ENV["FAKE_GUEST_OFFLINE_RATE"] = "1"
    post "/fake_guest/inbox", params: { confirmationCode: "abcde" }, as: :json
    assert_response :service_unavailable
  ensure
    ENV.delete("FAKE_GUEST_OFFLINE_RATE")
  end

  test "end to end: offline guest, retries, delivery, ack, then no more sends" do
    online = false
    sent = []
    worker = DeliveryWorker.new(store: @store, channel: ->(b) { sent << b.code; online })
    post_booking
    t0 = Time.now
    worker.tick(t0)
    worker.tick(t0 + 1.5)
    assert_equal 2, sent.size

    online = true
    worker.tick(t0 + 4)
    code = sent.last
    assert_equal 3, sent.size

    post "/bookings/#{code}/ack"
    worker.tick(t0 + 100)
    assert_equal 3, sent.size
    get "/#{code}"
    assert_equal "acknowledged", response.parsed_body.dig("delivery", "status")
  end
end
