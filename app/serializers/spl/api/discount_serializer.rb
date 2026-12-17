# frozen_string_literal: true

module Spl
  module Api
    # One SPL (Sparta) discount row. Replaces the Spree 5 `AdjustmentSerializer`
    # the gem attached to the cart (label, amount, display_amount, eligible),
    # plus the Sparta provenance the storefront and TETA need.
    class DiscountSerializer < ::Spree::Api::V3::BaseSerializer
      typelize label: :string,
               external_source_type: :string,
               external_name: [:string, { nullable: true }],
               trade_agreement_number: [:string, { nullable: true }],
               line_item_id: [:string, { nullable: true }],
               fulfillment_id: [:string, { nullable: true }],
               eligible: :boolean

      attributes :label

      attribute(:external_source_type) { |row| Spl::Discounts.external_source_type(row) }
      attribute(:external_name) { |row| Spl::Discounts.external_name(row) }
      attribute(:trade_agreement_number) { |row| Spl::Discounts.trade_agreement_number(row) }
      # Spree 6 rows exist only while they apply; kept for clients of the 5.x field.
      attribute(:eligible) { |_row| true }

      prefixed_id_attributes :line_item, :fulfillment

      money_attributes :amount, :display_amount
    end
  end
end
