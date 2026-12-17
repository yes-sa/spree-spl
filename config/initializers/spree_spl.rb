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

# SPL rows are read-only for staff in the Admin API (Spl::DiscountGuard).
Rails.application.config.to_prepare do
  Spree::Discount.include(Spl::DiscountGuard::ReadOnly) unless Spree::Discount.include?(Spl::DiscountGuard::ReadOnly)

  # Admin API has two parallel anchors (BaseController, ResourceController).
  [Spree::Api::V3::Admin::BaseController, Spree::Api::V3::Admin::ResourceController].each do |anchor|
    anchor.include(Spl::DiscountGuard::AdminRequest) unless anchor.include?(Spl::DiscountGuard::AdminRequest)
  end

  discounts_endpoint = Spree::Api::V3::Admin::Orders::DiscountsController
  discounts_endpoint.prepend(Spl::DiscountGuard::DiscountsEndpoint) unless discounts_endpoint.ancestors.include?(Spl::DiscountGuard::DiscountsEndpoint)
end
