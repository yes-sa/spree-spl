# frozen_string_literal: true

require 'rails_helper'

# Owner ruling: SPL discount rows are read-only for staff, as in the Spree 5 panel.
RSpec.describe 'Admin API: SPL discount rows are read-only', type: :request do
  include_context 'API v3 Admin authenticated'

  let(:order) { create(:order_with_line_items, store: store, line_items_count: 2, state: 'complete') }
  let(:spl_line_item) { order.line_items.first }
  let(:other_line_item) { order.line_items.second }
  let!(:spl_row) { create_spl_discount(spl_line_item, amount: -4, label: 'Club') }
  let!(:admin_row) do
    create(:discount, line_item: other_line_item, order: order, kind: 'manual', amount: -1, label: 'Goodwill')
  end
  let(:base) { "/api/v3/admin/orders/#{order.prefixed_id}" }

  def expect_refused
    expect(response).to have_http_status(:unprocessable_content)
    expect(json_response['error']).to include('code' => 'spl_discount_not_editable')
    expect(json_response.dig('error', 'message')).to be_present
    expect(spl_row.reload).to have_attributes(amount: -4, label: 'Club')
  end

  describe 'discounts endpoint' do
    it 'refuses to update an SPL row' do
      patch "#{base}/discounts/#{spl_row.prefixed_id}", params: { amount: '-1.00', label: 'Changed' }, headers: headers,
                                                        as: :json

      expect_refused
    end

    it 'refuses to delete an SPL row' do
      delete "#{base}/discounts/#{spl_row.prefixed_id}", headers: headers, as: :json

      expect_refused
    end

    it 'still lists SPL rows' do
      get "#{base}/discounts", headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to include(spl_row.prefixed_id)
    end

    it 'keeps other manual rows editable' do
      delete "#{base}/discounts/#{admin_row.prefixed_id}", headers: headers, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::Discount.exists?(admin_row.id)).to be(false)
    end
  end

  describe 'line item edits' do
    it 'refuses to remove a line item that carries an SPL row' do
      delete "#{base}/items/#{spl_line_item.prefixed_id}", headers: headers, as: :json

      expect_refused
      expect(Spree::LineItem.exists?(spl_line_item.id)).to be(true)
    end

    it 'lets the quantity change and leaves the SPL row as Sparta wrote it' do
      patch "#{base}/items/#{spl_line_item.prefixed_id}", params: { quantity: 3 }, headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(spl_row.reload).to have_attributes(amount: -4, label: 'Club')
    end

    it 'lets a line item without SPL rows go' do
      delete "#{base}/items/#{other_line_item.prefixed_id}", headers: headers, as: :json

      expect(response.status).to be < 300
    end
  end

  describe 'order changes' do
    %w[remove_discount update_discount].each do |kind|
      it "refuses a #{kind} action on an SPL row" do
        action = { kind: kind, discount_id: spl_row.prefixed_id }
        action[:amount] = '-1.00' if kind == 'update_discount'

        post "#{base}/order_changes", params: { actions: [action], confirm: true }, headers: headers, as: :json

        expect_refused
      end
    end
  end

  describe 'flows that leave the rows alone' do
    it 'cancels the order (and enqueues the Sparta refund) with the SPL row kept' do
      expect do
        Spree::Events.enable do
          patch "#{base}/cancel", headers: headers, as: :json
        end
      end.to have_enqueued_job(UpdateSpartaStateJob).with(order.token, 'C', order.number, order.store)

      expect(response).to have_http_status(:ok)
      expect(spl_row.reload.amount).to eq(-4)
    end
  end

  describe 'outside the Admin API' do
    it 'lets the SPL services rewrite and remove the rows' do
      spl_row.update!(amount: -5)
      RemoveSpartaDiscountService.destroy_all_sparta_adjustments(order)

      expect(Spree::Discount.exists?(spl_row.id)).to be(false)
    end

    it 'refuses inside an admin request whatever the caller' do
      Spl::DiscountGuard.admin_request do
        expect { spl_row.destroy }.to raise_error(Spl::DiscountGuard::ReadOnlyError)
        expect { spl_row.update(metadata: {}) }.to raise_error(Spl::DiscountGuard::ReadOnlyError)
      end
    end
  end
end
