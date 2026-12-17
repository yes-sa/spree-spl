# frozen_string_literal: true

Spree::Core::Engine.add_routes do
  namespace :api, defaults: { format: 'json' } do
    namespace :v3 do
      namespace :store do
        # Loyalty account of the signed-in customer (legacy v3 routes kept by name).
        resource :customer, only: [] do
          patch :login_code, to: 'spl/customer_loyalty#login_code'
          patch :registration_code, to: 'spl/customer_loyalty#registration_code'
          post :connect_loyalty_account, to: 'spl/customer_loyalty#connect_loyalty_account'
          post :register_loyalty_account, to: 'spl/customer_loyalty#register_loyalty_account'
          get :loyalty, to: 'spl/customer_loyalty#show'
          patch :loyalty, to: 'spl/customer_loyalty#update'
          get 'loyalty/coupons', to: 'spl/customer_loyalty#coupons'
        end

        resources :carts, only: [] do
          member do
            # Legacy v3 route, kept by name.
            patch :update_spl_card_activate, to: 'spl/cart_loyalty#update_spl_card_activate'
          end
          get 'spl', to: 'spl/cart_loyalty#show'
          get 'spl/coupons', to: 'spl/cart_loyalty#coupons'
          post 'spl/coupons/activate', to: 'spl/cart_loyalty#activate_coupon'
          post 'spl/coupons/deactivate', to: 'spl/cart_loyalty#deactivate_coupon'
          post 'spl/discount_codes', to: 'spl/cart_loyalty#apply_discount_code'
          delete 'spl/discount_codes(/:code)', to: 'spl/cart_loyalty#remove_discount_code', constraints: { code: %r{[^/]+} }
        end
      end

      namespace :admin do
        resources :orders, only: [] do
          get 'spl', to: 'spl/orders#show'
        end
      end
    end
  end
end
