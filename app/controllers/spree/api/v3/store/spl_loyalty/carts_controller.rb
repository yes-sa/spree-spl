# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Store
        module SplLoyalty
          # Club (SPL/Sparta) actions on a cart. Replaces the Spree 5 checkout
          # controller actions (activate_coupon, deactivate_coupon,
          # apply_discount_code, remove_discount_code, the coupon list in the
          # checkout sidebar) and the API v3 `update_spl_card_activate`.
          #
          # Mutations answer with the standard cart (`spl_discounts` included).
          class CartsController < Store::BaseController
            include Spree::Api::V3::CartResolvable
            include Spree::Api::V3::OrderLock
            include ::BooleanHelper
            include ::ErrorHandlingHelper

            before_action :find_cart, only: %i[show coupons]
            before_action :find_cart!, except: %i[show coupons]

            # GET /api/v3/store/carts/:cart_id/spl
            def show
              render json: ::Spl::Api::LoyaltyState.cart(@cart)
            end

            # PATCH /api/v3/store/carts/:id/update_spl_card_activate
            def update_spl_card_activate
              if params.dig('spl', 'card_active').nil?
                @cart.errors.add(:base, I18n.t('order.loyalty_card_missing'))
                return render_errors(@cart.errors)
              end

              with_order_lock do
                ::Spl::Metafields.set_card_active(@cart, cast_boolean(params.dig('spl', 'card_active')))
                @cart.order_promotions.destroy_all if @cart.promotions.any?
                @cart.reload
                PromotionSwitcherService.new(@cart, true).call
                @spl_repriced = true
                render_cart
              end
            end

            # GET /api/v3/store/carts/:cart_id/spl/coupons
            def coupons
              list, session_expired = ::Spl::CustomerData.coupons_safely(@cart.customer, current_store)
              render json: { data: Array(list), session_expired: session_expired }
            end

            # POST /api/v3/store/carts/:cart_id/spl/coupons/activate
            def activate_coupon
              change_coupon(::Spl::Coupons::ActivateCouponService)
            end

            # POST /api/v3/store/carts/:cart_id/spl/coupons/deactivate
            def deactivate_coupon
              change_coupon(::Spl::Coupons::DeactivateCouponService)
            end

            # POST /api/v3/store/carts/:cart_id/spl/discount_codes
            def apply_discount_code
              return head :not_found unless ::Spree::Spl.config.manual_discount_codes?

              with_order_lock do
                result = ::Spl::ManualCoupons::ApplyService.new(
                  @cart, params[:discount_code].presence || params[:coupon_code],
                  user: @cart.customer, store: current_store
                ).call
                @spl_repriced = true
                result.success? ? render_cart : render_discount_code_failure(result)
              end
            end

            # DELETE /api/v3/store/carts/:cart_id/spl/discount_codes(/:code)
            def remove_discount_code
              return head :not_found unless ::Spree::Spl.config.manual_discount_codes?

              with_order_lock do
                ::Spl::ManualCoupons::RemoveService.new(
                  @cart, params[:code].presence || params[:discount_code].presence || params[:coupon_code],
                  user: @cart.customer, store: current_store
                ).call
                @spl_repriced = true
                render_cart
              end
            end

            private

            # Spree 5 `checkout#activate_coupon` / `#deactivate_coupon`, both
            # modes (`reprice_on_coupon_change`). Errors are translated like the
            # storefront did (Spl::ErrorTranslator) and returned as 422.
            def change_coupon(service_class)
              customer = @cart.customer
              service_class.new(customer, @cart.store, params[:coupon_code]).call
              recalculate_after_coupon_change! if ::Spree::Spl.config.reprice_on_coupon_change
              render_cart
            rescue StandardError => e
              render_spl_error(e, customer)
            end

            def recalculate_after_coupon_change!
              @cart.reload
              RemoveSpartaDiscountService.destroy_all_sparta_adjustments(@cart)
              ::Spl::RecalculateOrderService.bump_coupon_version!(@cart)
              ::Spl::RecalculateOrderService.new(@cart.reload, user: @cart.customer, store: current_store, force: true).call
              @spl_repriced = true
            end

            def render_spl_error(error, model)
              model ||= @cart
              handle_spl_error(error, model)
              message = model.errors.full_messages.first.presence || error.message
              render_error(code: 'spl_error', message: message, status: :unprocessable_content)
            end

            def render_discount_code_failure(result)
              render_error(
                code: "spl_discount_code_#{result.error_key}",
                message: I18n.t("spl.discount_codes.errors.#{result.error_key}", default: result.error_key.to_s.humanize),
                status: :unprocessable_content,
                details: { code: result.code, non_valid_reasons: result.non_valid_reasons }
              )
            end
          end
        end
      end
    end
  end
end
