Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  constraints(code: /[A-Za-z0-9]{5}/) do
    resources :bookings, only: :create, param: :code do
      post :ack, on: :member
    end
    get ":code", to: "bookings#show"
  end

  # Simulated guest phone: demo only, never exposed in production.
  post "fake_guest/inbox", to: "fake_guest#inbox" if Rails.env.local?
end
