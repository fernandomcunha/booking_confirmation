require "test_helper"

class BookingsTest < ActionDispatch::IntegrationTest
  def post_booking(params = { reservationId: "R123", guest: "Ana", contact: SMS })
    post "/bookings", params:, as: :json
  end

  test "POST creates a booking without leaking the code in the response" do
    post_booking
    assert_response :created
    assert_equal({ "reservationId" => "R123", "status" => "pending" }, response.parsed_body)
  end

  test "POST requires reservationId, guest and a valid contact" do
    post_booking(reservationId: "R123", guest: "Ana")
    assert_response :unprocessable_content
    post_booking(reservationId: "R123", guest: "Ana", contact: { type: "fax", value: "1" })
    assert_response :unprocessable_content
    post_booking(reservationId: "R123", guest: "Ana", contact: { type: "sms", value: "" })
    assert_response :unprocessable_content
    post_booking(reservationId: "R123", guest: "Ana", contact: [ "sms", "x" ])
    assert_response :unprocessable_content
    post_booking(reservationId: "R123", guest: "Ana", contact: "sms")
    assert_response :unprocessable_content
  end

  test "PATCH contact changes where the code goes, until the ack" do
    post_booking
    code = @store.due.value!.first.code

    patch "/bookings/R123/contact", params: { contact: EMAIL }, as: :json
    assert_response :no_content
    get "/#{code}"
    assert_equal({ "type" => "email", "value" => "a***@example.com" }, response.parsed_body["contact"])

    patch "/bookings/R123/contact", params: { contact: { type: "fax", value: "1" } }, as: :json
    assert_response :unprocessable_content
    patch "/bookings/R123/contact", params: { contact: [ "email", "x" ] }, as: :json
    assert_response :unprocessable_content

    post "/bookings/#{code}/ack"
    patch "/bookings/R123/contact", params: { contact: SMS }, as: :json
    assert_response :conflict
    get "/#{code}"
    assert_equal "email", response.parsed_body.dig("contact", "type")
  end

  test "PATCH contact works with real-world reservation ids" do
    ids = [ "R123", "res-42", "RES_2026_001", "R.1", "2026.12.22-A", "ABC/9", "Reserva 7", "reserva-ação",
            "a@b.com", "x+y", "A" * 200 ]
    ids.each do |id|
      post_booking(reservationId: id, guest: "Ana", contact: SMS)
      assert_response :created, "POST #{id}"

      patch "/bookings/#{ERB::Util.url_encode(id)}/contact", params: { contact: EMAIL }, as: :json
      assert_response :no_content, "PATCH #{id}"
      assert_equal EMAIL, @store.due.value!.find { _1.reservation_id == id }.contact, "contact of #{id}"
    end
  end

  test "a numeric reservationId is saved as text, so the number and the text are the same booking" do
    post_booking(reservationId: 123, guest: "Ana", contact: SMS)
    assert_response :created
    post_booking(reservationId: "123", guest: "Ana", contact: SMS)
    assert_response :ok
    assert_equal 1, @store.due.value!.size

    patch "/bookings/123/contact", params: { contact: EMAIL }, as: :json
    assert_response :no_content
  end

  test "a number or an object as reservationId or guest does not break POST" do
    post_booking(reservationId: 7, guest: 42, contact: SMS)
    assert_response :created
    post_booking(reservationId: { a: 1 }, guest: [ "x" ], contact: SMS)
    assert_response :created
    post_booking(reservationId: nil, guest: "Ana", contact: SMS)
    assert_response :unprocessable_content
  end

  test "PATCH contact for an unknown reservation is 404" do
    patch "/bookings/unknown/contact", params: { contact: SMS }, as: :json
    assert_response :not_found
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

  test "GET never shows the full phone number or email" do
    post_booking
    get "/#{@store.due.value!.first.code}"
    assert_equal({ "type" => "sms", "value" => "***0000" }, response.parsed_body["contact"])
    assert_not_includes response.body, "5511999990000"
  end

  test "the request log hides the contact and the fake guest's `to`" do
    post_booking
    assert_equal "[FILTERED]", request.filtered_parameters["contact"]
    post "/fake_guest/inbox", params: { confirmationCode: "abcde", to: "+5511999990000" }, as: :json
    assert_equal "[FILTERED]", request.filtered_parameters["to"]
    assert_equal "abcde", request.filtered_parameters["confirmationCode"]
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
    post "/fake_guest/inbox", params: { confirmationCode: "abcde", to: "x" }, as: :json
    assert_response :service_unavailable
  ensure
    ENV.delete("FAKE_GUEST_OFFLINE_RATE")
  end

  test "end to end with a contact change: the new contact gets the retries, then the ack stops them" do
    to = []
    # the guest's device is offline for the first two sends and accepts the third
    worker = DeliveryWorker.new(store: @store, channel: ->(b) { to << b.contact[:value]; to.size > 2 })
    post_booking
    code = @store.due.value!.first.code
    t0 = Time.now
    worker.tick(t0)
    patch "/bookings/R123/contact", params: { contact: EMAIL }, as: :json
    worker.tick(t0 + 1)
    worker.tick(t0 + 5)
    assert_equal [ SMS[:value], EMAIL[:value], EMAIL[:value] ], to

    post "/bookings/#{code}/ack"
    worker.tick(t0 + 100)
    assert_equal 3, to.size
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
