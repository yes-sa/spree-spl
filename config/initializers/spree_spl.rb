# frozen_string_literal: true

# Spree 6 wiring of spree-spl (docs/SPREE6.md). In to_prepare so it survives
# code reloading; every prepend is guarded against running twice.
Rails.application.config.to_prepare do
  prepend_once = lambda do |target, mod|
    target.prepend(mod) unless target.ancestors.include?(mod)
  end

  # Totals and club precedence (replace the 5.x AdjustmentsUpdater /
  # OrderUpdater patches and RemoveSpartaDiscountService.destroy_not_spl_adjustments).
  prepend_once.call(Spree::Carts::RecalculateTotals, Spl::RecalculateTotalsDecorator)
  prepend_once.call(Spree::Adjusters::Promotion, Spl::PromotionAdjusterDecorator)

  # Store API: reprice on every cart response; register the Sparta sale on completion.
  prepend_once.call(Spree::Api::V3::CartResolvable, Spl::Api::CartRepricing)
  prepend_once.call(Spree::Api::V3::Store::CartsController, Spl::Api::CartCompletion)
end
