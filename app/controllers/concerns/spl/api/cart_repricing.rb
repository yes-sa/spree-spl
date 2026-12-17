# frozen_string_literal: true

module Spl
  module Api
    # Prepended to Spree::Api::V3::CartResolvable: every Store API response
    # carrying a cart reprices SPL first (Spl::StoreApiReprice). Actions that
    # already priced the cart set +@spl_repriced+.
    module CartRepricing
      protected

      def render_cart(status: :ok)
        spl_reprice_cart!
        super
      end

      def spl_reprice_cart!
        return if @spl_repriced || @cart.nil?

        @spl_repriced = true
        ::Spl::StoreApiReprice.call(cart: @cart, customer: current_user, store: current_store)
      end
    end
  end
end
