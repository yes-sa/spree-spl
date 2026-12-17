# frozen_string_literal: true

module Spl
  # Settles the Sparta transaction of an order.
  #
  # Spree 5 enqueued UpdateSpartaStateJob from OrderUpdater, the checkout
  # controller (confirm/complete) and the admin payment capture whenever
  # `payment_state == 'paid'` ('D' — confirm the pending sale) or
  # `state == 'canceled'` ('C' — refund it). Spree 6 announces both moments as
  # events; the job and its arguments are unchanged (and stay idempotent:
  # ORDER_NOT_FOUND / REQUEST_ALREADY_PROCESSED are ignored by the job).
  class OrderStateSubscriber < ::Spree::Subscriber
    subscribes_to 'order.paid', 'order.canceled', async: false

    on 'order.paid', :handle_paid
    on 'order.canceled', :handle_canceled

    private

    def handle_paid(event)
      enqueue(event, 'D')
    end

    def handle_canceled(event)
      enqueue(event, 'C')
    end

    def enqueue(event, state)
      order = ::Spree::Order.find_by_prefix_id(event.payload['id'])
      return unless order

      UpdateSpartaStateJob.perform_later(order.token, state, order.number, order.store)
    end
  end
end
