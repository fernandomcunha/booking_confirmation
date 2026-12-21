class BookingsController < ApplicationController
  def create
    reservation_id, guest = params.values_at(:reservationId, :guest)
    if reservation_id.blank? || guest.blank?
      return render json: { error: "reservationId and guest are required" }, status: :unprocessable_content
    end

    booking, created = store.create(reservation_id:, guest:).value!
    worker.wake if created
    render json: { reservationId: booking.reservation_id, status: booking.status }, status: created ? :created : :ok
  end

  def show
    booking = store.find(params[:code].downcase).value!
    return render json: { error: "not found" }, status: :not_found unless booking

    render json: {
      confirmationCode: booking.code, reservationId: booking.reservation_id, guest: booking.guest,
      createdAt: booking.created_at.utc.iso8601,
      delivery: { status: booking.status, attempts: booking.attempts, acknowledgedAt: booking.acked_at&.utc&.iso8601 }
    }
  end

  def ack
    store.ack(params[:code].downcase).value! ? head(:no_content) : head(:not_found)
  end

  private

  def store = Rails.configuration.x.store
  def worker = Rails.configuration.x.worker
end
