# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Store API: SPL on carts', type: :request do
  include_context 'API v3 Store guest'

  let(:cart) { create(:cart_with_line_items, store: store, line_items_count: 2, line_items_price: 50) }
  let(:headers) { api_key_headers.merge('x-spree-token' => cart.token) }

  before do
    store.update!(metadata: SplSpecHelpers::SPL_STORE_METADATA)
    Spl::Metafields.set_card_number(cart, '5100000000001')
    Spl::Metafields.set_card_active(cart, true)
    stub_sparta
  end

  describe 'GET /api/v3/store/carts/:id (reprice on render)' do
    subject(:get_cart) { get "/api/v3/store/carts/#{cart.prefixed_id}", headers: headers, as: :json }

    it 'asks Sparta (checkOnly) and returns the cart with its SPL discounts' do
      get_cart

      expect(response).to have_http_status(:ok)
      expect(sparta_sales.size).to eq(1)
      expect(sparta_sales.first).to include('checkOnly' => true, 'cardNo' => '5100000000001', 'no' => cart.token)
      expect(json_response['spl_discounts'].size).to eq(2)
      expect(json_response['spl_discounts'].first).to include(
        'label' => 'Club discount', 'external_source_type' => 'SPL', 'external_name' => 'UH1. Club discount',
        'trade_agreement_number' => 'UH1', 'eligible' => true, 'amount' => '-1.00'
      )
      expect(json_response['spl_discounts'].map { |row| row['line_item_id'] })
        .to match_array(cart.line_items.map(&:prefixed_id))
      expect(cart.reload.discount_total).to eq(-2)
    end

    it 'sends an empty card number when the card is switched off' do
      Spl::Metafields.set_card_active(cart, false)

      get_cart

      expect(sparta_sales.first['cardNo']).to eq('')
    end

    context 'with store_api_reprice :fingerprint' do
      around do |example|
        with_spl_config(store_api_reprice: :fingerprint, promotion_switcher_status_result: true) { example.run }
      end

      it 'skips Sparta while the basket is unchanged' do
        get_cart
        get "/api/v3/store/carts/#{cart.prefixed_id}", headers: headers, as: :json

        expect(sparta_sales.size).to eq(1)
      end
    end

    context 'with store_api_reprice :off' do
      around { |example| with_spl_config(store_api_reprice: :off) { example.run } }

      it 'does not call Sparta' do
        get_cart

        expect(sparta_requests).to be_empty
        expect(json_response['spl_discounts']).to eq([])
      end
    end

    context 'when the host guard refuses' do
      around do |example|
        with_spl_config(store_api_reprice_guard: ->(_cart, _customer) { false }) { example.run }
      end

      it 'does not call Sparta' do
        get_cart

        expect(sparta_requests).to be_empty
      end
    end

    context 'when the host guard asks to reprice without the customer' do
      let(:customer) { create(:user) }
      let(:cart) { create(:cart_with_line_items, store: store, customer: customer) }
      let(:headers) do
        api_key_headers.merge('Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(customer)}")
      end

      around do |example|
        with_spl_config(store_api_reprice_guard: ->(_cart, _customer) { :without_customer }) { example.run }
      end

      it "does not copy the customer's card onto the cart" do
        Spl::Metafields.set_card_number(customer, '5100000000009')
        Spl::Metafields.set_card_active(customer, true)

        get_cart

        expect(sparta_sales.first['cardNo']).to eq('5100000000001')
        expect(Spl::Metafields.card_number(cart)).to eq('5100000000001')
      end
    end

    context 'when the customer has a club card' do
      let(:customer) { create(:user) }
      let(:cart) { create(:cart_with_line_items, store: store, customer: customer) }
      let(:headers) do
        api_key_headers.merge('Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(customer)}")
      end

      it 'copies the card onto the cart before asking Sparta' do
        Spl::Metafields.set_card_number(customer, '5100000000009')
        Spl::Metafields.set_card_active(customer, true)

        get_cart

        expect(sparta_sales.first['cardNo']).to eq('5100000000009')
      end
    end

    context 'when Sparta fails' do
      before { stub_sparta(error_code: 'SOMETHING_WRONG') }

      it 'still renders the cart, without SPL discounts' do
        create_spl_discount(cart.line_items.first, amount: -3)

        get_cart

        expect(response).to have_http_status(:ok)
        expect(json_response['spl_discounts']).to eq([])
      end
    end
  end

  describe 'POST /api/v3/store/carts/:id/items (cart change)' do
    let(:variant) { create(:variant, product: create(:product, store: store)) }

    it 'reprices with the new line' do
      post "/api/v3/store/carts/#{cart.prefixed_id}/items", params: { variant_id: variant.prefixed_id, quantity: 1 },
                                                            headers: headers, as: :json

      expect(response).to have_http_status(:created).or have_http_status(:ok)
      expect(sparta_sales.last['basket'].size).to eq(3)
      expect(json_response['spl_discounts'].size).to eq(3)
    end
  end

  describe 'GET /api/v3/store/carts/:cart_id/spl' do
    it 'returns the loyalty state of the cart' do
      create_spl_discount(cart.line_items.first, amount: -3, label: 'Club')

      get "/api/v3/store/carts/#{cart.prefixed_id}/spl", headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('id' => cart.prefixed_id, 'card_number' => '5100000000001', 'card_active' => true,
                                       'discount_total' => '-3.00', 'manual_discount_codes' => [])
      expect(json_response['discounts'].first).to include('label' => 'Club', 'amount' => '-3.00')
    end

    it 'requires the cart token' do
      get "/api/v3/store/carts/#{cart.prefixed_id}/spl", headers: api_key_headers, as: :json

      expect(response.status).to be_in([401, 403, 404])
    end
  end

  describe 'PATCH /api/v3/store/carts/:id/update_spl_card_activate' do
    it 'switches the card off and reprices without it' do
      patch "/api/v3/store/carts/#{cart.prefixed_id}/update_spl_card_activate",
            params: { spl: { card_active: 'false' } }, headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(Spl::Metafields.card_active(cart)).to be(false)
      expect(sparta_sales.size).to eq(1)
      expect(sparta_sales.first['cardNo']).to eq('')
    end

    it 'drops the Spree promotions of the cart' do
      promotion = create(:promotion_with_item_adjustment, code: nil, kind: :automatic, store: store)
      cart.promotions << promotion

      patch "/api/v3/store/carts/#{cart.prefixed_id}/update_spl_card_activate",
            params: { spl: { card_active: true } }, headers: headers, as: :json

      expect(cart.reload.promotions).to be_empty
    end

    it 'answers 422 without the flag' do
      patch "/api/v3/store/carts/#{cart.prefixed_id}/update_spl_card_activate", params: { spl: {} }, headers: headers,
                                                                                as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(sparta_requests).to be_empty
    end
  end

  describe 'manual discount codes' do
    let(:path) { "/api/v3/store/carts/#{cart.prefixed_id}/spl/discount_codes" }

    around { |example| with_spl_config(manual_discount_codes: true) { example.run } }

    it 'sends the code to Sparta and keeps it when Sparta accepts it' do
      stub_sparta(coupons: [{ 'code' => 'VERONA10', 'valid' => true }])

      post path, params: { discount_code: 'verona10' }, headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(sparta_sales.last['coupons']).to eq(['VERONA10'])
      expect(Spl::ManualCoupons.for_order(cart.reload)).to eq(['VERONA10'])
    end

    it 'answers 422 with the Sparta reasons when the code is not valid' do
      stub_sparta(coupons: [{ 'code' => 'VERONA10', 'valid' => false, 'nonValidReasons' => ['EXPIRED'] }])

      post path, params: { discount_code: 'VERONA10' }, headers: headers, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']).to include('code' => 'spl_discount_code_not_valid')
      expect(json_response.dig('error', 'details')).to eq('code' => 'VERONA10', 'non_valid_reasons' => ['EXPIRED'])
      expect(Spl::ManualCoupons.for_order(cart.reload)).to eq([])
    end

    it 'answers 422 for a malformed code without calling Sparta' do
      post path, params: { discount_code: 'bad-code!' }, headers: headers, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']).to include('code' => 'spl_discount_code_invalid_format')
      expect(sparta_requests).to be_empty
    end

    it 'removes a code' do
      Spl::ManualCoupons.set!(cart, ['VERONA10'])

      delete "#{path}/VERONA10", headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(Spl::ManualCoupons.for_order(cart.reload)).to eq([])
      expect(sparta_sales.last).not_to have_key('coupons')
    end

    context 'when the feature is off' do
      around { |example| with_spl_config(manual_discount_codes: false) { example.run } }

      it 'answers 404' do
        post path, params: { discount_code: 'VERONA10' }, headers: headers, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'POST /api/v3/store/carts/:id/complete' do
    let(:cart) { create(:cart_ready_to_complete, store: store) }

    it 'registers the final sale (checkOnly false) and carries the SPL discounts onto the order' do
      post "/api/v3/store/carts/#{cart.prefixed_id}/complete", headers: headers, as: :json

      expect(response).to have_http_status(:ok), response.body
      expect(sparta_sales.map { |sale| sale['checkOnly'] }).to include(false)

      order = Spree::Order.find_by!(token: cart.token)
      rows = Spl::Discounts.for_owner(order)
      expect(rows.size).to eq(order.line_items.size)
      expect(rows.first.metadata.to_h).to include('external_source_type' => 'SPL', 'trade_agreement_number' => 'UH1')
      expect(order.discount_total).to eq(rows.sum(:amount))
      expect(Spl::Metafields.card_number(order)).to eq('5100000000001')
      expect(json_response['spl_discounts'].size).to eq(rows.size)
    end
  end
end
