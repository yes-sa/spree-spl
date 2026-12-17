# frozen_string_literal: true

# Writes the discounts of a Sparta `/api/tx/sale` answer as SPL discount rows
# (Spree 6 `Spree::Discount`, see Spl::Discounts) — one per line item in the
# legacy mode, one per Sparta discount when `multi_coupon_adjustments` is on.
class ApplySpartaDiscountService
  SPL_SOURCE_TYPE = Spl::Discounts::SOURCE_TYPE

  def initialize(response, order)
    @basket = response['response']['basket']
    @line_items = order.line_items
    @order = order
    @response = response
  end

  def call
    return unless response_valid?
    return ApplySpartaMultiCouponDiscountService.new(response, order).call if ::Spree::Spl.config.multi_coupon_adjustments

    apply_legacy_adjustments
  end

  private

  attr_accessor :basket, :line_items, :order, :response

  def response_valid?
    response['errorCode'] == '0' && response['response'].present? && response['response']['basket'].present?
  end

  def apply_legacy_adjustments # rubocop:disable Metrics/AbcSize
    line_items.each do |line_item|
      sparta_item = basket.find { |i| i['pos'] == line_item['id'] }
      spl_adjustment_present_and_spl_discounts_nil?(sparta_item, line_item)
      next if sparta_item['discounts'].nil?

      label = sparta_item&.fetch('discounts')&.first&.fetch('name')&.split('. ')&.last
      preferences(sparta_item:)
      amount = -sparta_item&.fetch('discountGross') # Negative value for discount
      discounts_present?(line_item, label)
      update_sparta_adjustment(line_item, label, amount)
      create_sparta_adjustment(order, amount, label, line_item)
    end
    RemoveSpartaDiscountService.destroy_not_spl_adjustments(order)
  end

  def spl_adjustment_present_and_spl_discounts_nil?(sparta_item, line_item)
    return false unless sparta_item['discounts'].nil? && Spl::Discounts.for_line_item(line_item).exists?

    RemoveSpartaDiscountService.destroy_inactive_adjustments(Spl::Discounts.for_line_item(line_item), line_item, order)
  end

  def discounts_present?(line_item, label)
    discounts = Spl::Discounts.for_line_item(line_item).to_a
    return if discounts.blank? # rubocop:disable Style/ReturnNilInPredicateMethodDefinition

    return if discounts.map(&:label).include?(label) # rubocop:disable Style/ReturnNilInPredicateMethodDefinition

    RemoveSpartaDiscountService.destroy_inactive_adjustments(Spl::Discounts.for_line_item(line_item), line_item, order)
  end

  def create_sparta_adjustment(order, amount, label, line_item)
    return if amount.zero? || line_item.discounts.reload.find_by(label: label, amount: amount).present?

    Spl::Discounts.create(
      line_item,
      amount: amount,
      label: label,
      external_name: preferences[:preferred_external_name],
      trade_agreement_number: preferences[:preferred_trade_agreement_number]
    )

    order.reload.recalculate_totals!
  end

  def update_sparta_adjustment(line_item, label, amount)
    discounts = line_item.discounts.reload
    return if amount.zero? || discounts.find_by(label: label).nil?
    return if discounts.find_by(label: label, amount: amount).present?

    discounts.find_by(label: label).update(amount: amount)
  end

  # Memoized on purpose: the legacy service took the trade agreement of the
  # first discounted basket line for every line (pinned by spec).
  def preferences(sparta_item: nil)
    external_name = sparta_item&.fetch('discounts')&.first&.fetch('name')
    trade_agreement_number = external_name&.split('.')&.first

    @preferences ||= {
      preferred_external_source_type: SPL_SOURCE_TYPE,
      preferred_trade_agreement_number: trade_agreement_number,
      preferred_external_name: external_name
    }
  end
end
