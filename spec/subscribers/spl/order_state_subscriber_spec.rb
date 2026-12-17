# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Spl::OrderStateSubscriber do
  let(:order) { create(:order, state: 'complete') }

  it 'is registered with Spree' do
    expect(Spree.subscribers).to include(described_class)
  end

  it "confirms the Sparta sale ('D') when the order is paid" do
    expect do
      Spree::Events.enable { order.publish_event('order.paid') }
    end.to have_enqueued_job(UpdateSpartaStateJob).with(order.token, 'D', order.number, order.store)
  end

  it "refunds the Sparta sale ('C') when the order is canceled" do
    expect do
      Spree::Events.enable { order.publish_event('order.canceled') }
    end.to have_enqueued_job(UpdateSpartaStateJob).with(order.token, 'C', order.number, order.store)
  end

  it 'ignores other order events' do
    expect do
      Spree::Events.enable { order.publish_event('order.placed') }
    end.not_to have_enqueued_job(UpdateSpartaStateJob)
  end

  context 'through Spree workflows' do
    it 'enqueues the refund when Spree::Orders::Cancel runs' do
      expect do
        Spree::Events.enable { Spree::Orders::Cancel.call(order: order) }
      end.to have_enqueued_job(UpdateSpartaStateJob).with(order.token, 'C', order.number, order.store)
    end
  end
end
