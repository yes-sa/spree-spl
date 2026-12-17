# frozen_string_literal: true

# Removes SPL discount rows (Spree 6 `Spree::Discount`, see Spl::Discounts).
#
# Spree 5 first flagged the adjustments ineligible, recalculated, then
# destroyed them. Spree 6 rows have no eligibility: they are destroyed and the
# owner's totals recalculated, which leaves the same end state.
class RemoveSpartaDiscountService
  SPL_SOURCE_TYPE = Spl::Discounts::SOURCE_TYPE

  def self.destroy_all_sparta_adjustments(order)
    order.line_items.each do |line_item|
      discounts = Spl::Discounts.for_line_item(line_item)
      next unless discounts.exists?

      destroy_adjustments(discounts, line_item, order)
    end

    return unless Spl::ShippingBasketLine.enabled?

    order.fulfillments.each do |shipment|
      destroy_shipment_spl_adjustments(shipment, order)
    end
  end

  def self.destroy_shipment_spl_adjustments(shipment, order)
    discounts = Spl::Discounts.for_fulfillment(shipment)
    return if discounts.blank?

    discounts.destroy_all
    recalculate(order)
  end

  def self.destroy_inactive_adjustments(adjustments, line_item, order)
    destroy_adjustments(adjustments, line_item, order)
  end

  # SPL takes precedence over Spree promotions on line items: once any line
  # carries an SPL discount, the other discount rows on line items go. The
  # promotion adjuster does not write them back while SPL rows exist (see
  # Spl::PromotionAdjusterDecorator).
  def self.destroy_not_spl_adjustments(order)
    return unless Spl::Discounts.any_on_line_items?(order)

    others = Spree::Discount.where(line_item_id: order.line_items.select(:id))
                            .where.not(id: Spl::Discounts.for_owner(order).select(:id))
    return unless others.exists?

    others.destroy_all
    recalculate(order)
  end

  def self.recalculate(order)
    order.reload.recalculate_totals!
  end

  private_class_method def self.destroy_adjustments(adjustments, line_item, order)
    adjustments.destroy_all
    line_item.reload
    recalculate(order)
  end
end
