# frozen_string_literal: true

module Spl
  # Club precedence. Spree 5: once any line item carried an SPL adjustment,
  # RemoveSpartaDiscountService.destroy_not_spl_adjustments removed every other
  # adjustment on line items, while order-level and shipment promotions stayed.
  # Spree 6 regenerates promotion rows on every recalculation, so instead the
  # promotion adjuster offers no actions of the suppressed scopes while the
  # cart has SPL rows on line items; its own cleanup then drops the stale rows.
  # Scopes: `Spree::Spl.config.suppress_promotion_scopes` (default [:line_item]).
  module PromotionAdjusterDecorator
    private

    def discount_actions(scope)
      return [] if spl_suppresses?(scope)

      super
    end

    def spl_suppresses?(scope)
      scopes = Array(::Spree::Spl.config.suppress_promotion_scopes).map(&:to_sym)
      return false unless scopes.include?(scope.to_sym)

      @spl_rows_on_line_items = Spl::Discounts.any_on_line_items?(order) if @spl_rows_on_line_items.nil?
      @spl_rows_on_line_items
    end
  end
end
