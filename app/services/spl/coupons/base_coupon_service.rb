# frozen_string_literal: true

require 'json'

module Spl
  module Coupons
    class BaseCouponService
      class BaseCouponServiceError < StandardError; end
      include SplServiceHelper
      include ErrorHandlingHelper
      include LoginCheckHelper

      def satisfied_preconditions?(metadata)
        user_has_metadata?(metadata) &&
          logged_user?(@user)
      end

      def user_has_metadata?(metadata)
        metadata.present?
      end
    end
  end
end
