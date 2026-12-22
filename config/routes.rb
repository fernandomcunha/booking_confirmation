Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  constraints(code: /[A-Za-z0-9]{5}/) do
    resources :bookings, only: :create, param: :code do
      post :ack, on: :member
    end
    get ":code", to: "bookings#show"
  end

  # Keyed by reservationId: the client that made the booking never gets the code.
  # `format: false` and the constraint keep dots, so "R.1" is not read as id "R" with format "1".
  patch "bookings/:reservation_id/contact", to: "bookings#update_contact",
                                             format: false, constraints: { reservation_id: /[^\/]+/ }

  # Simulated guest device: demo only, never exposed in production.
  post "fake_guest/inbox", to: "fake_guest#inbox" if Rails.env.local?
end
