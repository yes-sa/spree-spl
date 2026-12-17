# frozen_string_literal: true

module Spree
  class Promotion
    module Rules
      # Eligible when the buyer has an active, Sparta-validated club card.
      # Spree 6: the promotable is a cart during checkout (or a draft order),
      # and the buyer is `customer` (was `user`).
      class UserFromClub < PromotionRule
        def applicable?(promotable)
          promotable.is_a?(Spree::Order) || promotable.is_a?(Spree::Cart)
        end

        def eligible?(order, _options = {})
          unless user_card_active?(order) && user_card_valid?(order)
            eligibility_errors.add(:base, eligibility_error_message(:no_user_specified))
          end
          eligibility_errors.empty?
        end

        private

        def user_card_active?(order)
          return false if order.customer.nil?

          ::Spl::Metafields.card_active(order.customer) == true
        end

        def user_card_valid?(order)
          ::Spl::ValidateCardService.new(::Spl::Metafields.card_number(order.customer), order.customer, order.store).call
        end
      end
    end
  end
end
