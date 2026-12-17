# frozen_string_literal: true

module Spl
  module Api
    # Prepended to Spree::Api::V3::Store::CartsController.
    #
    # Spree 5 sent the final `/api/tx/sale` with `checkOnly: false` from the
    # checkout before_action on the confirm submission, registering the pending
    # Sparta transaction that UpdateSpartaStateJob later confirms ('D') or
    # refunds ('C'). The Spree 6 equivalent is the completion request; it runs
    # before the cart is locked, so no HTTP call happens inside the lock.
    module CartCompletion
      def self.prepended(base)
        base.before_action :spl_register_sale, only: :complete
      end

      private

      def spl_register_sale
        cart = find_cart!
        return if performed? || cart.nil? || cart.completed? || !cart.line_items.exists?

        PromotionSwitcherService.new(cart, false).call
      rescue ActiveRecord::RecordNotFound
        nil
      rescue StandardError => e
        ::Spree::Spl.report_error('SPL final sale failed', cart_id: cart&.id, error: "#{e.class}: #{e.message}")
        nil
      end
    end
  end
end
