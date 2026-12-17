# frozen_string_literal: true

module Spl
  module Api
    # JSON bodies of the SPL read endpoints (Store and Admin API).
    module LoyaltyState
      module_function

      # @param cart [Spree::Cart, Spree::Order]
      def cart(cart, params: {})
        {
          id: cart.prefixed_id,
          card_number: ::Spl::Metafields.card_number(cart),
          card_active: ::Spl::Metafields.card_active(cart),
          discounts: discounts(cart, params: params),
          discount_total: format('%.2f', ::Spl::Discounts.for_owner(cart).sum(:amount)),
          manual_discount_codes: ::Spl::ManualCoupons.for_order(cart),
          last_sale_coupons: ::Spl::ManualCoupons.last_sale_results(cart)
        }
      end

      # Admin view of a cart or order: adds the Sparta transaction state.
      def admin(record, params: {})
        metadata = record.metadata.to_h.stringify_keys
        cart(record, params: params).merge(
          number: record.number,
          token: record.token,
          spl_tx_no: metadata['spl_tx_no'].presence || record.token,
          spl_tx_attempt: metadata['spl_tx_attempt'],
          spl_coupon_version: metadata['spl_coupon_version'],
          spl_basket_fingerprint: metadata[::Spl::RecalculateOrderService::FINGERPRINT_KEY]
        )
      end

      def customer(customer, store:, expand: [])
        body = {
          card_number: ::Spl::Metafields.card_number(customer),
          card_active: ::Spl::Metafields.card_active(customer),
          accept_terms: ::Spl::Metafields.accept_terms(customer),
          verona_club: ::Spl::CustomerData.verona_club?(customer),
          connected: ::Spl::CustomerData.connected?(customer),
          phone: customer.phone
        }
        if expand.include?('me')
          me, expired = ::Spl::CustomerData.me_safely(customer, store)
          body[:me] = me
          body[:session_expired] = expired
        end
        body
      end

      def discounts(record, params: {})
        ::Spl::Discounts.for_owner(record).order(:id).map do |row|
          ::Spl::Api::DiscountSerializer.new(row, params: params).to_h
        end
      end
    end
  end
end
