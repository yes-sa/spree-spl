# frozen_string_literal: true

module Spree
  module Spl
    class Engine < ::Rails::Engine
      engine_name 'spree_spl'

      # Prepends live in config/initializers/spree_spl.rb (to_prepare).
      # Registries are appended once, after Spree core seeded them.
      config.after_initialize do
        Spree.subscribers << ::Spl::OrderStateSubscriber unless Spree.subscribers.include?(::Spl::OrderStateSubscriber)

        rules = Rails.application.config.spree.promotions.rules
        rules << Spree::Promotion::Rules::UserFromClub unless rules.include?(Spree::Promotion::Rules::UserFromClub)

        # `spl_discounts` on Store API carts and orders (Spree 5: `adjustments` on the v2/v3 cart).
        spl_discounts = ->(record) { ::Spl::Discounts.for_owner(record).order(:id) }
        %i[cart_serializer order_serializer admin_order_serializer].each do |serializer|
          Spree.api.extension_fields.association(serializer, many: :spl_discounts,
                                                             serializer: 'Spl::Api::DiscountSerializer',
                                                             value: spl_discounts)
        rescue Spree::Api::ExtensionFields::DuplicateField
          nil
        end
      end
    end
  end
end
