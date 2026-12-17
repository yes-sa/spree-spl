# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ApplySpartaDiscountService, type: :service do
  let(:store) { Spree::Store.default || create(:store, default: true) }
  let(:cart) { create(:cart, store: store) }

  let(:variant1) { create(:variant, price: 6.75, sku: 'BS49252-BZ020-PSA000-000') }
  let(:variant2) { create(:variant, price: 7.73, sku: 'BS49252-BZ020-PSA000-001') }

  let!(:line_item1) { create(:line_item, cart: cart, order: nil, variant: variant1, quantity: 1, price: 6.75) }
  let!(:line_item2) { create(:line_item, cart: cart, order: nil, variant: variant2, quantity: 3, price: 7.73) }

  let(:external_name) { 'K2555L. Choose your benefit 2025 -600 Kč při nákupu od 3 000 Kč' }
  let(:label) { 'Choose your benefit 2025 -600 Kč při nákupu od 3 000 Kč' }

  let(:base_response) do
    {
      'errorCode' => '0',
      'response' => {
        'basket' => sparta_basket
      }
    }
  end

  let(:sparta_basket) do
    [
      {
        'productCode' => 'TESTPRD1',
        'quantity' => 1.0,
        'amountGross' => 6.75,
        'discountGross' => 0.0,
        'discounts' => nil,
        'pos' => line_item1.id
      },
      {
        'productCode' => 'TESTPRD4',
        'quantity' => 3.0,
        'amountGross' => 23.2,
        'discountGross' => 0.8,
        'discounts' => [
          {
            'name' => external_name,
            'amount' => 0.8
          }
        ],
        'pos' => line_item2.id
      }
    ]
  end

  let(:service) { described_class.new(base_response, cart) }

  def spl_rows(line_item)
    Spl::Discounts.for_line_item(line_item).to_a
  end

  before { cart.recalculate_totals! }

  describe '#call' do
    it 'creates an SPL discount row for discounted items' do
      service.call

      row = spl_rows(line_item2).first

      expect(row).to have_attributes(kind: 'manual', amount: -0.8, label: label, cart_id: cart.id, order_id: nil)
      expect(row.metadata.to_h).to eq(
        'external_source_type' => 'SPL',
        'trade_agreement_number' => 'K2555L',
        'external_name' => external_name
      )
    end

    it 'counts the SPL rows in the totals' do
      service.call

      expect(cart.reload.discount_total).to eq(-0.8)
      expect(line_item2.reload.discount_total).to eq(-0.8)
      expect(cart.total).to eq(6.75 + (3 * 7.73) - 0.8)
    end

    it 'does NOT create rows for items with no discounts' do
      service.call

      expect(spl_rows(line_item1)).to be_empty
    end

    context 'with another discount row on a line item' do
      before do
        create(:discount, line_item: line_item2, cart: cart, order: nil, kind: 'manual', amount: -5, label: 'OLD_PROMO')
      end

      it 'removes non-SPL rows once the SPL discount is written' do
        expect { service.call }.to change { spl_rows(line_item2).count }.by(1)
        expect(line_item2.discounts.reload.where(label: 'OLD_PROMO')).to be_empty
      end
    end

    it 'updates an existing SPL row instead of creating a new one' do
      existing = create_spl_discount(line_item2, amount: -0.5, label: label)

      service.call

      expect(existing.reload.amount).to eq(-0.8)
      expect(spl_rows(line_item2).count).to eq(1)
    end

    it 'replaces SPL rows whose label is no longer returned' do
      create_spl_discount(line_item2, amount: -0.5, label: 'Old benefit')

      service.call

      expect(spl_rows(line_item2).map(&:label)).to eq([label])
    end

    it 'takes the trade agreement of the first discounted line for every line (legacy memo)' do
      sparta_basket[0]['discounts'] = [{ 'name' => 'AAA1. First', 'amount' => 0.5 }]
      sparta_basket[0]['discountGross'] = 0.5

      service.call

      expect(Spl::Discounts.trade_agreement_number(spl_rows(line_item2).first)).to eq('AAA1')
      expect(Spl::Discounts.external_name(spl_rows(line_item2).first)).to eq('AAA1. First')
    end

    context 'when multi_coupon_adjustments is enabled' do
      around { |example| with_spl_config(multi_coupon_adjustments: true) { example.run } }

      it 'updates the existing SPL row by external name' do
        existing = create_spl_discount(line_item2, amount: -0.5, label: label, external_name: external_name,
                                                   trade_agreement_number: 'K2555L')

        service.call

        expect(existing.reload.amount).to eq(-0.8)
        expect(spl_rows(line_item2).count).to eq(1)
      end

      it 'creates one row per coupon when Sparta returns multiple discounts' do
        sparta_basket[1]['discountGross'] = 1.5
        sparta_basket[1]['discounts'] = [
          { 'name' => '123L.Dla Patryka', 'amount' => 0.8 },
          { 'name' => 'V468#1.Kupon 20%', 'amount' => 0.7 }
        ]

        service.call

        rows = spl_rows(line_item2)
        expect(rows.map(&:label)).to contain_exactly('Dla Patryka', 'Kupon 20%')
        expect(rows.map { |row| Spl::Discounts.trade_agreement_number(row) }).to contain_exactly('123L', 'V468#1')
        expect(cart.reload.discount_total).to eq(-1.5)
      end
    end

    it 'removes SPL rows when the Sparta discount becomes nil' do
      create_spl_discount(line_item2, amount: -0.8, label: label)

      sparta_basket[1]['discounts'] = nil
      sparta_basket[1]['discountGross'] = 0.0

      service.call

      expect(spl_rows(line_item2)).to be_empty
      expect(cart.reload.discount_total).to eq(0)
    end

    it 'does nothing when errorCode != 0' do
      base_response['errorCode'] = '123'

      service.call

      expect(line_item2.discounts.reload).to be_empty
    end

    it "does nothing when response['basket'] is missing" do
      base_response['response']['basket'] = nil

      service.call

      expect(line_item2.discounts.reload).to be_empty
    end

    context 'on a completed order' do
      let(:order) { create(:order_with_line_items, line_items_count: 1) }
      let(:service) { described_class.new(base_response, order) }
      let(:sparta_basket) do
        [{ 'quantity' => 1.0, 'discountGross' => 1.0, 'discounts' => [{ 'name' => 'X1. Promo', 'amount' => 1.0 }],
           'pos' => order.line_items.first.id }]
      end

      it 'writes the row with the order as owner' do
        service.call

        row = Spl::Discounts.for_owner(order).first
        expect(row).to have_attributes(order_id: order.id, cart_id: nil, amount: -1.0, label: 'Promo')
      end
    end
  end
end
