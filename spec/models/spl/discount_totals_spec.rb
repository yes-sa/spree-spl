# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'SPL discount rows in Spree 6 totals' do
  let(:cart) { create(:cart) }
  let!(:line_item) { create(:line_item, cart: cart, order: nil, quantity: 1, price: 100) }
  let!(:other_line_item) { create(:line_item, cart: cart, order: nil, quantity: 1, price: 50) }

  describe Spl::Discounts do
    it 'writes a manual Discount row with the Sparta metadata, owned by the cart' do
      row = create_spl_discount(line_item, amount: -7, label: 'Club', external_name: 'UH1. Club', trade_agreement_number: 'UH1')

      expect(row).to have_attributes(kind: 'manual', cart_id: cart.id, order_id: nil, line_item_id: line_item.id)
      expect(described_class.spl?(row)).to be(true)
      expect(described_class.for_owner(cart)).to contain_exactly(row)
      expect(described_class.external_name(row)).to eq('UH1. Club')
    end

    it 'does not treat other manual rows as SPL' do
      other = create(:discount, line_item: line_item, cart: cart, order: nil, kind: 'manual', amount: -1, label: 'Admin')

      expect(described_class.spl?(other)).to be(false)
      expect(described_class.for_owner(cart)).to be_empty
    end

    it 'returns an unsaved row for an invalid amount instead of raising (legacy non-bang create)' do
      row = described_class.create(line_item, amount: 5, label: 'Bad', external_name: nil, trade_agreement_number: nil)

      expect(row).not_to be_persisted
    end
  end

  describe Spl::RecalculateTotalsDecorator do
    before do
      create_spl_discount(line_item, amount: -10)
      create(:discount, line_item: other_line_item, cart: cart, order: nil, kind: 'manual', amount: -5, label: 'Admin')
      cart.recalculate_totals!
    end

    it 'counts SPL rows in discount_total of the line item and the cart, like Spree 5 promo_total' do
      expect(line_item.reload.discount_total).to eq(-10)
      expect(other_line_item.reload.discount_total).to eq(0)
      expect(cart.reload.discount_total).to eq(-10)
    end

    it 'leaves total and adjustment_total as Spree computes them (every row counted once)' do
      expect(cart.reload.total).to eq(135)
      expect(cart.adjustment_total).to eq(-15)
    end

    context 'with a host source added to discount_total_external_sources' do
      around do |example|
        with_spl_config(discount_total_external_sources: %w[SPL VERONA_FREE_SHIPPING]) { example.run }
      end

      it 'counts those manual rows too' do
        create(:discount, line_item: other_line_item, cart: cart, order: nil, kind: 'manual', amount: -2, label: 'Credit',
                          metadata: { 'external_source_type' => 'VERONA_FREE_SHIPPING' })
        cart.recalculate_totals!

        expect(cart.reload.discount_total).to eq(-12)
        expect(other_line_item.reload.discount_total).to eq(-2)
      end
    end

    context 'with count_spl_in_discount_total off' do
      around { |example| with_spl_config(count_spl_in_discount_total: false) { example.run } }

      it 'keeps Spree 6 semantics' do
        cart.recalculate_totals!

        expect(cart.reload.discount_total).to eq(0)
        expect(line_item.reload.discount_total).to eq(0)
        expect(cart.total).to eq(135)
      end
    end
  end

  describe Spl::PromotionAdjusterDecorator do
    let(:promotion) { create(:promotion_with_item_adjustment, adjustment_rate: 3, code: nil, kind: :automatic, store: cart.store) }

    def promotion_rows
      Spree::Discount.where(cart_id: cart.id, kind: 'promotion')
    end

    before do
      cart.promotions << promotion
      cart.recalculate_totals!
    end

    it 'lets line item promotions apply while the cart has no SPL rows' do
      expect(promotion_rows.count).to eq(2)
    end

    it 'suppresses line item promotions while the cart has SPL rows on line items' do
      create_spl_discount(line_item, amount: -10)
      cart.reload.recalculate_totals!

      expect(promotion_rows).to be_empty
      expect(cart.reload.discount_total).to eq(-10)
    end

    it 'brings the promotions back once the SPL rows are gone' do
      row = create_spl_discount(line_item, amount: -10)
      cart.reload.recalculate_totals!
      row.destroy!
      cart.reload.recalculate_totals!

      expect(promotion_rows.count).to eq(2)
    end

    context 'with suppression switched off' do
      around { |example| with_spl_config(suppress_promotion_scopes: []) { example.run } }

      it 'stacks promotions and SPL rows' do
        create_spl_discount(line_item, amount: -10)
        cart.reload.recalculate_totals!

        expect(promotion_rows.count).to eq(2)
        expect(cart.reload.discount_total).to eq(-16)
      end
    end
  end
end
