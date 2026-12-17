# frozen_string_literal: true

module Spl
  # Prepended to Spree::Adjusters::Promotion.
  #
  # 1. Club precedence. Spree 5: once any line item carried an SPL adjustment,
  #    RemoveSpartaDiscountService.destroy_not_spl_adjustments removed every
  #    other adjustment on line items, while order-level and shipment
  #    promotions stayed. Spree 6 regenerates promotion rows on every
  #    recalculation, so the adjuster offers no actions of the suppressed scopes
  #    while the cart has SPL rows on line items; its own cleanup then drops the
  #    stale rows. Scopes: `Spree::Spl.config.suppress_promotion_scopes`
  #    (default [:line_item]).
  #
  # 2. Order-level promotions on the Spree 5 base (owner ruling). Spree 5 made
  #    one order adjustment of `min(item_total + ship_total - shipping_discount,
  #    calculator(order))`, blind to the SPL adjustments on the lines. Spree 6
  #    caps the amount at, and distributes it over, each line's base *after*
  #    the discounts already on it, SPL rows included, so a large SPL discount
  #    would shrink the order promotion. While the order-level step runs, SPL
  #    rows are left out of that base: the promotion amount is the 3.2.0 one,
  #    shared over the lines in proportion to their amounts.
  #    Switch off with `Spree::Spl.config.order_promotions_ignore_spl = false`.
  module PromotionAdjusterDecorator
    private

    def discount_actions(scope)
      return [] if spl_suppresses?(scope)

      super
    end

    def order_level_candidates
      spl_order_level_base { super }
    end

    def apply_order_level_discount
      spl_order_level_base { super }
    end

    def discountable_base(adjustable)
      base = super
      return base unless @spl_order_level_base && adjustable.is_a?(::Spree::LineItem)

      # SPL amounts are negative: subtracting them puts them back into the base.
      base - Spl::Discounts.for_line_item(adjustable).sum(:amount)
    end

    def spl_order_level_base
      return yield unless ::Spree::Spl.config.order_promotions_ignore_spl

      previous = @spl_order_level_base
      @spl_order_level_base = true
      yield
    ensure
      @spl_order_level_base = previous
    end

    def spl_suppresses?(scope)
      scopes = Array(::Spree::Spl.config.suppress_promotion_scopes).map(&:to_sym)
      return false unless scopes.include?(scope.to_sym)

      @spl_rows_on_line_items = Spl::Discounts.any_on_line_items?(order) if @spl_rows_on_line_items.nil?
      @spl_rows_on_line_items
    end
  end
end
