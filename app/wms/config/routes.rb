Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api do
    namespace :v1 do
      resources :receipts, only: :create # 반입확정 (RECEIPT_CONFIRM)
    end
  end
end
