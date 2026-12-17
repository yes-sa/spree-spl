# frozen_string_literal: true

Spree::Core::Engine.add_routes do
  namespace :api, defaults: { format: 'json' } do
    namespace :v3 do
      namespace :store do
        # Loyalty account of the signed-in customer (legacy v3 routes kept by name).
        resource :customer, only: [] do
          patch :login_code, to: 'spl_loyalty/customers#login_code'
          patch :registration_code, to: 'spl_loyalty/customers#registration_code'
          post :connect_loyalty_account, to: 'spl_loyalty/customers#connect_loyalty_account'
          post :register_loyalty_account, to: 'spl_loyalty/customers#register_loyalty_account'
          get :loyalty, to: 'spl_loyalty/customers#show'
          patch :loyalty, to: 'spl_loyalty/customers#update'
          get 'loyalty/coupons', to: 'spl_loyalty/customers#coupons'
        end

        resources :carts, only: [] do
          member do
            # Legacy v3 route, kept by name.
            patch :update_spl_card_activate, to: 'spl_loyalty/carts#update_spl_card_activate'
          end
          get 'spl', to: 'spl_loyalty/carts#show'
          get 'spl/coupons', to: 'spl_loyalty/carts#coupons'
          post 'spl/coupons/activate', to: 'spl_loyalty/carts#activate_coupon'
          post 'spl/coupons/deactivate', to: 'spl_loyalty/carts#deactivate_coupon'
          post 'spl/discount_codes', to: 'spl_loyalty/carts#apply_discount_code'
          delete 'spl/discount_codes(/:code)', to: 'spl_loyalty/carts#remove_discount_code', constraints: { code: %r{[^/]+} }
        end
      end

      namespace :admin do
        resources :orders, only: [] do
          get 'spl', to: 'spl_loyalty/orders#show'
        end
      end
    end
  end
end
