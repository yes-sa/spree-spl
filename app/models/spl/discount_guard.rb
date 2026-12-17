# frozen_string_literal: true

module Spl
  # SPL discount rows are read-only for staff (owner ruling; the Spree 5 panel
  # could not edit or delete them). Spree 6 Admin API lets staff update and
  # delete any `manual` Discount row, and removing or changing a line item can
  # update or destroy the rows on it, so:
  #
  # * every Admin API request runs inside DiscountGuard.admin_request;
  # * Spree::Discount (DiscountGuard::ReadOnly) refuses to update or destroy an
  #   SPL row while one is running, whichever workflow tries it;
  # * the Admin API answers 422 `spl_discount_not_editable` in the Spree 6
  #   error envelope (and the discounts endpoint checks up front).
  #
  # Sparta itself (the gem's services, the Store API) is not an Admin API
  # request and keeps writing the rows. Writes that skip callbacks
  # (`update_columns`, `delete_all`) are not caught; Spree's order workflows
  # destroy discount rows through callbacks.
  module DiscountGuard
    class ReadOnlyError < StandardError; end

    STATE_KEY = :spl_discount_guard_admin_request
    ERROR_CODE = 'spl_discount_not_editable'

    module_function

    def admin_request
      previous = ActiveSupport::IsolatedExecutionState[STATE_KEY]
      ActiveSupport::IsolatedExecutionState[STATE_KEY] = true
      yield
    ensure
      ActiveSupport::IsolatedExecutionState[STATE_KEY] = previous
    end

    def active?
      ActiveSupport::IsolatedExecutionState[STATE_KEY] == true
    end

    # SPL as stored: an update that rewrites the metadata is judged by the row it changes.
    def stored_spl?(discount)
      return false if discount.new_record?

      kind = discount.attribute_in_database(:kind)
      metadata = (discount.attribute_in_database(:metadata) || {}).to_h.stringify_keys
      kind == Spl::Discounts::KIND && metadata['external_source_type'] == Spl::Discounts::SOURCE_TYPE
    end

    def check!(discount)
      return unless active? && stored_spl?(discount)

      raise ReadOnlyError, message
    end

    def message
      I18n.t('spl.discounts.errors.read_only', default: 'Club (SPL) discounts come from Sparta and cannot be changed.')
    end

    # Included into Spree::Discount.
    module ReadOnly
      extend ActiveSupport::Concern

      included do
        before_update { Spl::DiscountGuard.check!(self) }
        before_destroy(prepend: true) { Spl::DiscountGuard.check!(self) }
      end
    end

    # Prepended to Spree::Api::V3::Admin::Orders::DiscountsController.
    module DiscountsEndpoint
      def self.prepended(base)
        base.before_action :spl_refuse_spl_discount, only: %i[update destroy]
      end

      private

      def spl_refuse_spl_discount
        return unless @resource && Spl::DiscountGuard.stored_spl?(@resource)

        render_error(code: ERROR_CODE, message: Spl::DiscountGuard.message, status: :unprocessable_content)
      end
    end

    # Included into Spree::Api::V3::Admin::BaseController and ::ResourceController.
    module AdminRequest
      extend ActiveSupport::Concern

      included do
        around_action { |_controller, action| Spl::DiscountGuard.admin_request(&action) }
        rescue_from Spl::DiscountGuard::ReadOnlyError do |error|
          render_error(code: Spl::DiscountGuard::ERROR_CODE, message: error.message, status: :unprocessable_content)
        end
      end
    end
  end
end
