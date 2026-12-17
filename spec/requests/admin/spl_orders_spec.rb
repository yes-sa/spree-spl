# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Admin API: SPL view of an order', type: :request do
  include_context 'API v3 Admin authenticated'

  let(:order) { create(:order_with_line_items, store: store, line_items_count: 1, state: 'complete') }

  before do
    create_spl_discount(order.line_items.first, amount: -4, label: 'Club', external_name: 'UH1. Club')
    Spl::Metafields.set_card_number(order, '5100000000001')
    order.update!(metadata: { 'spl_tx_no' => "#{order.token}-2", 'spl_tx_attempt' => 2,
                              'spl_manual_coupons' => ['VERONA10'] })
  end

  it 'returns the card, SPL rows and Sparta transaction state' do
    get "/api/v3/admin/orders/#{order.prefixed_id}/spl", headers: headers, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response).to include(
      'id' => order.prefixed_id, 'number' => order.number, 'card_number' => '5100000000001',
      'spl_tx_no' => "#{order.token}-2", 'spl_tx_attempt' => 2, 'manual_discount_codes' => ['VERONA10'],
      'discount_total' => '-4.00'
    )
    expect(json_response['discounts'].first).to include('label' => 'Club', 'external_name' => 'UH1. Club')
  end

  it 'requires an admin' do
    get "/api/v3/admin/orders/#{order.prefixed_id}/spl", headers: {}, as: :json

    expect(response.status).to be_in([401, 403])
  end

  it 'adds spl_discounts to the order serializer' do
    get "/api/v3/admin/orders/#{order.prefixed_id}", headers: headers, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['spl_discounts'].first).to include('label' => 'Club', 'amount' => '-4.00')
  end
end
