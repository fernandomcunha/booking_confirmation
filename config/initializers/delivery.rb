Rails.application.config.after_initialize do
  store = BookingStore.new(ENV.fetch("BOOKINGS_FILE", Rails.root.join("tmp", "bookings-#{Rails.env}.json")))
  worker = DeliveryWorker.new(store:, channel: WebhookChannel.new)
  Rails.configuration.x.store = store
  Rails.configuration.x.worker = worker
  worker.start if defined?(Rails::Server) # only in the web server, not in console/tests
end
