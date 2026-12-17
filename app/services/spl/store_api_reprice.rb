# frozen_string_literal: true

module Spl
  # Reprices a Store API cart against Sparta (checkOnly) before it is rendered.
  #
  # Spree 5 asked Sparta from the Rails storefront on every cart/checkout view
  # and after every cart change (host: RecalculateOrderService with force: true)
  # and from the API v3 `GET /carts/:id`. With a headless storefront every cart
  # response goes through `render_cart`, so this is the one seam. See
  # `Spree::Spl.config.store_api_reprice` and `store_api_reprice_guard`.
  module StoreApiReprice
    module_function

    # @return [Spree::Cart, nil]
    def call(cart:, customer:, store:)
      mode = ::Spree::Spl.config.store_api_reprice&.to_sym
      return if mode.nil? || mode == :off
      return unless cart.is_a?(::Spree::Cart) && cart.persisted? && !cart.completed?

      verdict = ::Spree::Spl.config.store_api_reprice_guard&.call(cart, customer)
      return if verdict == false

      # :without_customer — reprice, but do not copy the customer's card onto
      # the cart (Spree 5 host passed `user: nil` when the club session expired).
      user = verdict == :without_customer ? nil : customer
      ::Spl::RecalculateOrderService.new(cart, user: user, store: store || cart.store, force: mode == :force).call
    rescue StandardError => e
      ::Spree::Spl.report_error('SPL cart reprice failed', cart_id: cart&.id, error: "#{e.class}: #{e.message}")
      nil
    end
  end
end
