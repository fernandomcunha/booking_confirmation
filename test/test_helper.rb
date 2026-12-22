ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "tmpdir"

class ActiveSupport::TestCase
  SMS = { type: "sms", value: "+5511999990000" }.freeze
  EMAIL = { type: "email", value: "ana@example.com" }.freeze

  setup do
    @dir = Dir.mktmpdir
    @store = BookingStore.new(File.join(@dir, "bookings.json"))
    Rails.configuration.x.store = @store
    Rails.configuration.x.worker = DeliveryWorker.new(store: @store, channel: ->(_) { true })
  end

  teardown { FileUtils.remove_entry(@dir) }
end
