Booking = Data.define(:code, :reservation_id, :guest, :contact, :created_at, :attempts, :next_attempt_at, :acked_at) do
  def self.from_json(hash)
    times = %i[created_at next_attempt_at acked_at].to_h { |key| [ key, hash[key] && Time.iso8601(hash[key]) ] }
    new(**hash, **times)
  end

  # For responses and logs: "ana@example.com" -> "a***@example.com", "+5511999990000" -> "***0000"
  def self.mask(value)
    name, domain = value.split("@", 2)
    domain ? "#{name[0]}***@#{domain}" : "***#{value.last(4)}"
  end

  def acknowledged? = !acked_at.nil?
  def status = acknowledged? ? "acknowledged" : "pending"
  def due?(now) = !acknowledged? && next_attempt_at <= now
end

Booking::CONTACT_TYPES = %w[sms email].freeze # a constant inside the block above would belong to Object
