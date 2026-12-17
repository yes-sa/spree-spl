# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Admin
        module SplLoyalty
          # Read-only club (SPL/Sparta) view of an order for the dashboard:
          # card, SPL discount rows, typed codes, Sparta transaction number and
          # the last `/api/tx/sale` coupon results. Spree 5 showed this data in
          # the Rails admin through the order's adjustments and metadata.
          # TODO(dashboard plugin): render it on the order page.
          class OrdersController < ::Spree::Api::V3::Admin::Orders::BaseController
            skip_before_action :set_resource, raise: false

            # GET /api/v3/admin/orders/:order_id/spl
            def show
              render json: ::Spl::Api::LoyaltyState.admin(@parent, params: serializer_params)
            end

            protected

            def model_class
              ::Spree::Order
            end

            def serializer_class
              ::Spl::Api::DiscountSerializer
            end
          end
        end
      end
    end
  end
end
