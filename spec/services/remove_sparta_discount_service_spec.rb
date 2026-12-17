# frozen_string_literal: true

require 'rails_helper'

RSpec.describe RemoveSpartaDiscountService, type: :service do
  let(:cart) { create(:cart) }

  let!(:line_item1) { create(:line_item, cart: cart, order: nil, quantity: 1, price: 10) }
  let!(:line_item2) { create(:line_item, cart: cart, order: nil, quantity: 2, price: 20) }

  def other_discount(line_item, amount:, label:)
    create(:discount, line_item: line_item, cart: cart, order: nil, kind: 'manual', amount: amount, label: label)
  end

  describe '.destroy_all_sparta_adjustments' do
    let!(:spl_li1) { create_spl_discount(line_item1, amount: -5, label: 'SPARTA_DISCOUNT_LI1') }
    let!(:other_li1) { other_discount(line_item1, amount: -3, label: 'PROMO_LI1') }
    let!(:other_li2) { other_discount(line_item2, amount: -4, label: 'PROMO_LI2') }

    before { cart.recalculate_totals! }

    it 'removes the SPL rows from all line items, keeps the others and recalculates' do
      expect(cart.reload.discount_total).to eq(-5)

      described_class.destroy_all_sparta_adjustments(cart)

      expect(Spree::Discount.exists?(spl_li1.id)).to be(false)
      expect(line_item1.discounts.reload).to contain_exactly(other_li1)
      expect(line_item2.discounts.reload).to contain_exactly(other_li2)
      expect(cart.reload.discount_total).to eq(0)
      expect(line_item1.reload.discount_total).to eq(0)
    end

    it 'does nothing when there are no SPL rows' do
      spl_li1.destroy!

      expect(cart).not_to receive(:recalculate_totals!)
      expect { described_class.destroy_all_sparta_adjustments(cart) }.not_to change(Spree::Discount, :count)
    end
  end

  describe '.destroy_inactive_adjustments' do
    let!(:spl1) { create_spl_discount(line_item1, amount: -5, label: 'SPARTA_1') }
    let!(:spl2) { create_spl_discount(line_item1, amount: -1, label: 'SPARTA_2') }

    it 'destroys the given rows and recalculates the owner' do
      cart.recalculate_totals!
      expect(cart.reload.discount_total).to eq(-6)

      described_class.destroy_inactive_adjustments(Spl::Discounts.for_line_item(line_item1), line_item1, cart)

      expect(Spl::Discounts.for_owner(cart)).to be_empty
      expect(cart.reload.discount_total).to eq(0)
    end

    it 'is safe when the relation is empty' do
      expect do
        described_class.destroy_inactive_adjustments(Spl::Discounts.for_line_item(line_item2), line_item2, cart)
      end.not_to raise_error
    end
  end

  describe '.destroy_not_spl_adjustments' do
    let!(:other_li1) { other_discount(line_item1, amount: -3, label: 'PROMO_LI1') }
    let!(:other_li2) { other_discount(line_item2, amount: -4, label: 'PROMO_LI2') }

    context 'when the cart has at least one SPL row' do
      let!(:spl_li2) { create_spl_discount(line_item2, amount: -2, label: 'SPARTA') }

      it 'removes every other row from the line items' do
        described_class.destroy_not_spl_adjustments(cart)

        expect(Spree::Discount.where(cart_id: cart.id)).to contain_exactly(spl_li2)
      end
    end

    context 'when the cart has no SPL rows' do
      it 'keeps all rows' do
        expect { described_class.destroy_not_spl_adjustments(cart) }.not_to change(Spree::Discount, :count)
      end
    end
  end

  describe 'Sparta delivery line' do
    let(:cart) { create(:cart_ready_for_delivery) }
    let(:fulfillment) { cart.fulfillments.first }

    around do |example|
      with_spl_config(shipping_product_code: 'UI00008-III00-000000-000') { example.run }
    end

    it 'also removes SPL rows from fulfillments' do
      create_spl_discount(fulfillment, amount: -1, label: 'Free delivery')

      described_class.destroy_all_sparta_adjustments(cart)

      expect(Spl::Discounts.for_fulfillment(fulfillment)).to be_empty
    end
  end
end
