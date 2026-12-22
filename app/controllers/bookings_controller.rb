class BookingsController < ApplicationController
  def create
    reservation_id, guest = params.values_at(:reservationId, :guest).map(&:to_s) # 123 and "123" are the same id
    contact = new_contact
    if reservation_id.blank? || guest.blank? || contact.nil?
      return render json: { error: "reservationId, guest and contact are required" }, status: :unprocessable_content
    end

    booking, created = store.create(reservation_id:, guest:, contact:).value!
    worker.wake if created
    render json: { reservationId: booking.reservation_id, status: booking.status }, status: created ? :created : :ok
  end

  def show
    booking = store.find(params[:code].downcase).value!
    return render json: { error: "not found" }, status: :not_found unless booking

    render json: {
      confirmationCode: booking.code, reservationId: booking.reservation_id, guest: booking.guest,
      contact: { type: booking.contact[:type], value: Booking.mask(booking.contact[:value]) },
      createdAt: booking.created_at.utc.iso8601,
      delivery: { status: booking.status, attempts: booking.attempts, acknowledgedAt: booking.acked_at&.utc&.iso8601 }
    }
  end

  def update_contact
    contact = new_contact
    unless contact
      return render json: { error: "contact needs type (sms or email) and value" }, status: :unprocessable_content
    end

    booking = store.change_contact(params[:reservation_id], contact).value!
    return head :not_found unless booking
    return render json: { error: "already acknowledged" }, status: :conflict if booking.acknowledged?

    worker.wake
    head :no_content
  end

  def ack
    store.ack(params[:code].downcase).value! ? head(:no_content) : head(:not_found)
  end

  private

  # { type: "sms" | "email", value: "..." }, or nil if the body is not valid
  def new_contact
    contact = params.slice(:contact).permit(contact: %i[type value])[:contact]
    return unless contact.is_a?(ActionController::Parameters) # a string or a list is not a contact

    type, value = contact.values_at(:type, :value)
    { type:, value: } if Booking::CONTACT_TYPES.include?(type) && value.is_a?(String) && value.present?
  end

  def store = Rails.configuration.x.store
  def worker = Rails.configuration.x.worker
end
