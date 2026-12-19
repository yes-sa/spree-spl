# frozen_string_literal: true

module Spree
  module Spl
    class Configuration
      # Opt-in flags. Defaults preserve historical gem behaviour for other apps.
      attr_accessor :error_reporter,
                    :multi_coupon_adjustments,
                    :basket_amount_gross,
                    :reprice_on_coupon_change,
                    :promotion_switcher_status_result,
                    :enhanced_discount_labels,
                    :manual_discount_codes,
                    :shipping_product_code,
                    :shipping_basket_pos,
                    :shipping_amount_resolver,
                    :count_spl_in_discount_total,
                    :discount_total_external_sources,
                    :suppress_promotion_scopes,
                    :order_promotions_ignore_spl,
                    :store_api_reprice,
                    :store_api_reprice_guard,
                    :http_open_timeout,
                    :http_read_timeout,
                    :http_write_timeout

      def initialize
        @error_reporter = ->(message, extra = {}) { Rails.logger.warn("[SPL] #{message} #{extra.inspect}") }
        @multi_coupon_adjustments = false
        @basket_amount_gross = :unit_price # :unit_price | :line_total
        @reprice_on_coupon_change = false
        @promotion_switcher_status_result = false
        @enhanced_discount_labels = false
        # Typed promo codes on /api/tx/sale `coupons[]` (host apps opt in).
        @manual_discount_codes = false
        # When set (e.g. host ERP shipping SKU), include delivery as a sale basket line.
        @shipping_product_code = nil
        @shipping_basket_pos = -1
        # Optional proc(order) -> Numeric|nil. Used only when shipping_product_code is set.
        @shipping_amount_resolver = nil

        # Spree 6 (docs/SPREE6.md):
        # SPL rows count in `discount_total` like they counted in Spree 5 `promo_total`.
        @count_spl_in_discount_total = true
        # `metadata['external_source_type']` values of manual Discount rows counted
        # that way. A host adds its own sources (Spree 5: its own adjuster added
        # e.g. the free-delivery credit to promo_total).
        @discount_total_external_sources = ['SPL'] # Spl::Discounts::SOURCE_TYPE (not autoloaded here)
        # Promotion scopes the promotion adjuster leaves out while SPL rows sit on
        # line items (Spree 5 removed every other line-item adjustment).
        @suppress_promotion_scopes = [:line_item]
        # Order-level promotions computed and shared on the line amounts before
        # SPL, as Spree 5 did (one order adjustment from item_total).
        @order_promotions_ignore_spl = true
        # Store API cart responses reprice against Sparta first:
        # :force (always ask Sparta), :fingerprint (only when the basket changed), :off.
        @store_api_reprice = :force
        # Optional proc(cart, customer) for host membership rules: false skips
        # repricing, :without_customer reprices without syncing the customer's
        # card onto the cart, anything else reprices normally.
        @store_api_reprice_guard = nil
        # Seconds for every Sparta HTTP call (Spl::HttpConnection); nil keeps
        # Net::HTTP's 60 s defaults.
        @http_open_timeout = nil
        @http_read_timeout = nil
        @http_write_timeout = nil
      end

      def manual_discount_codes?
        !!@manual_discount_codes
      end

      def shipping_basket_line_enabled?
        @shipping_product_code.present?
      end
    end

    def self.config = (@config ||= Configuration.new)
    def self.configure = yield(config)

    def self.report_error(message, extra = {})
      config.error_reporter&.call(message, extra)
    rescue StandardError => e
      Rails.logger.error("[SPL] error_reporter failed: #{e.class}: #{e.message}")
    end
  end
end
