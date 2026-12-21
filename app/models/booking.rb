Booking = Data.define(:code, :reservation_id, :guest, :created_at, :attempts, :next_attempt_at, :acked_at) do
  def self.from_json(hash)
    times = %i[created_at next_attempt_at acked_at].to_h { |key| [ key, hash[key] && Time.iso8601(hash[key]) ] }
    new(**hash, **times)
  end

  def acknowledged? = !acked_at.nil?
  def status = acknowledged? ? "acknowledged" : "pending"
  def due?(now) = !acknowledged? && next_attempt_at <= now
end
