# frozen_string_literal: true

module Spl
  # Spree 6 `discount_total` counts `promotion` discount rows only. In Spree 5
  # the SPL adjustments were part of `promo_total` on the line item (the gem's
  # AdjustmentsUpdater patch) and so of the order's `promo_total`. Prepended to
  # Spree::Carts::RecalculateTotals (and so to Spree::Orders::RecalculateTotals)
  # to keep SPL rows in `discount_total` of line items, fulfillments and the
  # cart/order. `adjustment_total` and `total` already include every discount
  # row in Spree 6. Switch off with `count_spl_in_discount_total = false`; other
  # manual sources (host credits) via `discount_total_external_sources`.
  module RecalculateTotalsDecorator
    private

    def fold_typed_rows
      super
      return unless ::Spree::Spl.config.count_spl_in_discount_total

      cart.discount_total += spl_discount_sums.values.sum(BigDecimal(0))
    end

    def refresh_discount_and_fee_columns
      @spl_discount_sums = nil
      super
    end

    def update_adjustable_columns(adjustable, attributes)
      if attributes.key?(:discount_total) && ::Spree::Spl.config.count_spl_in_discount_total
        key = [adjustable.class.base_class.name, adjustable.id]
        attributes = attributes.merge(discount_total: attributes[:discount_total] + spl_discount_sums.fetch(key, 0))
      end
      super
    end

    # @return [Hash{[String, Integer] => BigDecimal}] SPL amount per adjustable
    #   (rows of every source in `discount_total_external_sources`)
    def spl_discount_sums
      sources = ::Spree::Spl.config.discount_total_external_sources
      @spl_discount_sums ||= Spl::Discounts.with_external_sources(cart, sources)
                                           .each_with_object(Hash.new(BigDecimal(0))) do |row, sums|
        key = row.line_item_id ? [::Spree::LineItem.name, row.line_item_id] : [::Spree::Fulfillment.name, row.fulfillment_id]
        sums[key] += row.amount
      end
    end
  end
end
