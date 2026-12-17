# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ApplySpartaMultiCouponDiscountService, type: :service do
  let(:cart) { create(:cart_ready_for_delivery, shipping_cost: 15) }
  let(:line_item) { cart.line_items.first }
  let(:fulfillment) { cart.fulfillments.first }

  let(:basket) do
    [
      { 'pos' => line_item.id, 'discountGross' => 3.0,
        'discounts' => [{ 'name' => 'UH1.Club', 'amount' => 2.0 }, { 'name' => 'V9#1.Kupon', 'amount' => 1.0 }] },
      { 'pos' => -1, 'discountGross' => 5.0, 'discounts' => [{ 'name' => 'DLV1.Free delivery', 'amount' => 5.0 }] }
    ]
  end
  let(:response) { { 'errorCode' => '0', 'response' => { 'basket' => basket } } }

  around do |example|
    with_spl_config(multi_coupon_adjustments: true, shipping_product_code: 'UI00008-III00-000000-000') { example.run }
  end

  it 'writes one row per coupon on the line and the delivery discount on the fulfillment' do
    described_class.new(response, cart).call

    expect(Spl::Discounts.for_line_item(line_item).map { |row| [row.label, row.amount.to_f] })
      .to contain_exactly(['Club', -2.0], ['Kupon', -1.0])
    delivery = Spl::Discounts.for_fulfillment(fulfillment).sole
    expect(delivery).to have_attributes(amount: -5, cart_id: cart.id)
    expect(Spl::Discounts.trade_agreement_number(delivery)).to eq('DLV1')
  end

  it 'counts every SPL row in the totals' do
    described_class.new(response, cart).call

    cart.reload
    expect(cart.discount_total).to eq(-8)
    expect(fulfillment.reload.discount_total).to eq(-5)
    expect(cart.total).to eq(cart.item_total + cart.delivery_total - 8)
  end

  it 'drops coupons Sparta no longer returns and the delivery row when the delivery discount goes' do
    described_class.new(response, cart).call
    basket[0]['discounts'] = [{ 'name' => 'UH1.Club', 'amount' => 2.5 }]
    basket[0]['discountGross'] = 2.5
    basket[1]['discounts'] = nil
    basket[1]['discountGross'] = 0

    described_class.new(response, cart.reload).call

    expect(Spl::Discounts.for_line_item(line_item).map { |row| [row.label, row.amount.to_f] }).to eq([['Club', -2.5]])
    expect(Spl::Discounts.for_fulfillment(fulfillment)).to be_empty
    expect(cart.reload.discount_total).to eq(-2.5)
  end
end
