Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api do
    namespace :v1 do
      resources :receipts, only: :create # 반입확정 (RECEIPT_CONFIRM)
      # P09-02: four fixed document commands. The command name is fixed per path on the server (no dynamic route).
      post "inbound-orders", to: "inbound_orders#create"           # INBOUND_REGISTER
      post "arrivals", to: "arrivals#create"                       # ARRIVAL_REGISTER
      post "inbound-inspections", to: "inbound_inspections#create" # INSPECTION_REGISTER
      post "custody-returns", to: "custody_returns#create"         # CUSTODY_RETURN
      # P09-03: four fixed evidence paths (user mode only). No dynamic command route. The id segment accepts any
      # text without a slash so that a malformed id reaches the controller and answers 400 ID.
      post "count-evidences", to: "count_evidences#register"
      post "count-evidences/:id/approve", to: "count_evidences#approve", id: /[^\/]+/
      post "count-evidences/:id/cancel", to: "count_evidences#cancel", id: /[^\/]+/
      get "audit-events", to: "audit_events#index"
    end
  end
end
