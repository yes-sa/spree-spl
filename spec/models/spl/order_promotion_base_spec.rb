# frozen_string_literal: true

require 'rails_helper'

# Owner ruling: an order-level promotion amounts to exactly what 3.2.0 gave for
# the same cart. Spree 5.6 `CreateAdjustment#compute_amount(order)` was
#   -min(item_total + ship_total - shipping_discount, calculator.compute(order))
# with `compute` reading `order.amount` (= item_total), blind to the SPL
# adjustments on the lines. `spree_5_order_promotion` below is that formula.
RSpec.describe 'Order-level promotions next to SPL discounts' do
  let(:cart) { create(:cart, currency: 'USD') }
  let!(:line_item1) { create(:line_item, cart: cart, order: nil, quantity: 1, price: 100) }
  let!(:line_item2) { create(:line_item, cart: cart, order: nil, quantity: 1, price: 50) }

  def percent_promotion(percent)
    create(:promotion, code: nil, kind: :automatic, store: cart.store).tap do |promotion|
      calculator = Spree::Calculator::FlatPercentItemTotal.new(preferred_flat_percent: percent)
      Spree::Promotion::Actions::CreateAdjustment.create!(calculator: calculator, promotion: promotion)
    end
  end

  def flat_promotion(amount)
    create(:promotion_with_order_adjustment, weighted_order_adjustment_amount: amount, code: nil, kind: :automatic,
                                             store: cart.store)
  end

  def spree_5_order_promotion(calculator_amount, ship_total: 0)
    -[cart.item_total + ship_total, calculator_amount].min
  end

  def promotion_rows
    Spree::Discount.where(cart_id: cart.id, kind: 'promotion')
  end

  def apply(promotion)
    cart.promotions << promotion
    cart.reload.recalculate_totals!
    cart.reload
  end

  before do
    create_spl_discount(line_item1, amount: -30)
    create_spl_discount(line_item2, amount: -10)
  end

  it 'computes a percent promotion from item_total, before SPL (10% of 150, not of 110)' do
    apply(percent_promotion(10))

    expect(promotion_rows.sum(:amount)).to eq(spree_5_order_promotion(15))
    expect(promotion_rows.sum(:amount)).to eq(-15)
    expect(cart.discount_total).to eq(-15 - 40)
    expect(cart.total).to eq(150 - 40 - 15)
  end

  it 'shares it over the lines in proportion to their amounts, as the Spree 5 order row split' do
    apply(percent_promotion(10))

    expect(promotion_rows.find_by(line_item_id: line_item1.id).amount).to eq(-10)
    expect(promotion_rows.find_by(line_item_id: line_item2.id).amount).to eq(-5)
  end

  it 'applies a flat promotion in full' do
    apply(flat_promotion(20))

    expect(promotion_rows.sum(:amount)).to eq(spree_5_order_promotion(20))
    expect(cart.total).to eq(150 - 40 - 20)
  end

  context 'when SPL discounts leave less than the promotion' do
    before do
      Spl::Discounts.for_owner(cart).destroy_all
      create_spl_discount(line_item1, amount: -90)
      create_spl_discount(line_item2, amount: -40)
    end

    it 'still gives the 3.2.0 amount (capped by item_total only)' do
      apply(flat_promotion(100))

      expect(promotion_rows.sum(:amount)).to eq(spree_5_order_promotion(100))
      expect(promotion_rows.sum(:amount)).to eq(-100)
    end
  end

  context 'with order_promotions_ignore_spl off (Spree 6 semantics)' do
    around { |example| with_spl_config(order_promotions_ignore_spl: false) { example.run } }

    it 'computes from what SPL left on the lines' do
      Spl::Discounts.for_owner(cart).destroy_all
      create_spl_discount(line_item1, amount: -90)
      create_spl_discount(line_item2, amount: -40)

      apply(flat_promotion(100))

      expect(promotion_rows.sum(:amount)).to eq(-20)
    end
  end

  it 'gives the same amount with and without SPL rows' do
    apply(percent_promotion(10))
    with_spl = promotion_rows.sum(:amount)

    Spl::Discounts.for_owner(cart).destroy_all
    cart.reload.recalculate_totals!

    expect(promotion_rows.sum(:amount)).to eq(with_spl)
  end
end
