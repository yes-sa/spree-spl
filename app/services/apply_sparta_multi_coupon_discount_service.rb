# frozen_string_literal: true

# Opt-in multi-coupon path (Spree::Spl.config.multi_coupon_adjustments = true).
# Default ApplySpartaDiscountService keeps the legacy single-adjustment behaviour.
class ApplySpartaMultiCouponDiscountService # rubocop:disable Metrics/ClassLength
  SPL_SOURCE_TYPE = Spl::Discounts::SOURCE_TYPE

  def initialize(response, order)
    @basket = response['response']['basket']
    @line_items = order.line_items
    @order = order
    @response = response
  end

  def call
    line_items.each do |line_item|
      sparta_item = basket.find { |item| item['pos'].to_s == line_item.id.to_s }
      discounts = sparta_discounts_for(sparta_item)

      if discounts.empty?
        clear_spl_adjustments_for(line_item)
      else
        sync_spl_adjustments(line_item, discounts)
      end
    end
    sync_shipping_spl_adjustments
    RemoveSpartaDiscountService.destroy_not_spl_adjustments(order)
  end

  private

  attr_accessor :basket, :line_items, :order, :response

  def clear_spl_adjustments_for(line_item)
    adjustments = spl_adjustments_for(line_item)
    return if adjustments.blank?

    RemoveSpartaDiscountService.destroy_inactive_adjustments(adjustments, line_item, order)
  end

  def spl_adjustments_for(line_item)
    Spl::Discounts.for_line_item(line_item)
  end

  def sparta_discounts_for(sparta_item)
    return [] unless sparta_item
    return [] if sparta_item['discounts'].blank? || sparta_item['discountGross'].to_f.zero?

    sparta_item['discounts'].filter_map { |discount| build_discount_attrs(discount) }
  end

  def build_discount_attrs(discount)
    amount = discount['amount'].to_f
    return if amount.zero?

    external_name = discount['name'].to_s
    trade_agreement_number = external_name.split('.', 2).first
    {
      external_name: external_name,
      label: Spl::DiscountName.customer_label(external_name, trade_agreement_number: trade_agreement_number),
      trade_agreement_number: trade_agreement_number,
      amount: -amount.abs
    }
  end

  def sync_spl_adjustments(line_item, discounts)
    existing = spl_adjustments_for(line_item).to_a
    wanted_names = discounts.pluck(:external_name)

    stale = existing.reject { |adjustment| wanted_names.include?(Spl::Discounts.external_name(adjustment)) }
    remove_stale_adjustments(line_item, stale)

    discounts.each do |discount|
      adjustment = existing.find do |existing_adjustment|
        !stale.include?(existing_adjustment) && Spl::Discounts.external_name(existing_adjustment) == discount[:external_name]
      end

      if adjustment
        update_spl_adjustment(adjustment, discount, line_item)
      else
        create_spl_adjustment(line_item, discount)
      end
    end
  end

  def remove_stale_adjustments(line_item, stale)
    return if stale.empty?

    relation = Spree::Discount.where(id: stale.map(&:id))
    RemoveSpartaDiscountService.destroy_inactive_adjustments(relation, line_item, order)
  end

  def update_spl_adjustment(adjustment, discount, line_item)
    return if adjustment.amount == discount[:amount] && adjustment.label == discount[:label]

    adjustment.update(amount: discount[:amount], label: discount[:label])
    recalculate(line_item)
  end

  def create_spl_adjustment(line_item, discount)
    create_spl_discount(line_item, discount)
    recalculate(line_item)
  end

  def create_spl_discount(adjustable, discount)
    Spl::Discounts.create(
      adjustable,
      amount: discount[:amount],
      label: discount[:label],
      external_name: discount[:external_name],
      trade_agreement_number: discount[:trade_agreement_number]
    )
  end

  def recalculate(_adjustable = nil)
    order.reload.recalculate_totals!
  end

  def sync_shipping_spl_adjustments
    return unless Spl::ShippingBasketLine.enabled?

    shipment = order.fulfillments.first
    shipping_item = basket.find { |item| Spl::ShippingBasketLine.shipping_pos?(item['pos']) }
    discounts = sparta_discounts_for(shipping_item)

    return log_missing_shipment(discounts) unless shipment

    if discounts.empty?
      clear_spl_adjustments_for_shipment(shipment)
    else
      sync_spl_adjustments_for_shipment(shipment, discounts)
    end
  end

  def log_missing_shipment(discounts)
    return if discounts.empty?

    Rails.logger.info(
      "[SPL] Shipping discounts returned but order #{order.id} has no shipment yet; skipping apply"
    )
  end

  def clear_spl_adjustments_for_shipment(shipment)
    adjustments = spl_adjustments_for_shipment(shipment)
    return if adjustments.blank?

    RemoveSpartaDiscountService.destroy_shipment_spl_adjustments(shipment, order)
  end

  def spl_adjustments_for_shipment(shipment)
    Spl::Discounts.for_fulfillment(shipment)
  end

  def sync_spl_adjustments_for_shipment(shipment, discounts)
    existing = spl_adjustments_for_shipment(shipment).to_a
    wanted_names = discounts.pluck(:external_name)

    stale = existing.reject { |adjustment| wanted_names.include?(Spl::Discounts.external_name(adjustment)) }
    remove_stale_shipment_adjustments(shipment, stale)

    discounts.each do |discount|
      adjustment = find_shipment_adjustment(existing - stale, discount[:external_name])
      if adjustment
        update_spl_shipment_adjustment(adjustment, discount, shipment)
      else
        create_spl_shipment_adjustment(shipment, discount)
      end
    end

    recalculate
  end

  def find_shipment_adjustment(existing, external_name)
    existing.find do |adjustment|
      Spl::Discounts.external_name(adjustment) == external_name
    end
  end

  def remove_stale_shipment_adjustments(_shipment, stale)
    return if stale.empty?

    Spree::Discount.where(id: stale.map(&:id)).destroy_all
    recalculate
  end

  def update_spl_shipment_adjustment(adjustment, discount, _shipment)
    return if adjustment.amount == discount[:amount] && adjustment.label == discount[:label]

    adjustment.update(amount: discount[:amount], label: discount[:label])
    recalculate
  end

  def create_spl_shipment_adjustment(shipment, discount)
    create_spl_discount(shipment, discount)
    recalculate
  end
end
