# frozen_string_literal: true

namespace :spl do
  desc 'Create the SPL custom field definitions (spl.card_number, spl.card_active, consent.accept_spl_terms) for every store'
  task ensure_definitions: :environment do
    Spree::Store.find_each { |store| Spl::Metafields.ensure_definitions!(store) }
    puts 'SPL custom field definitions ensured.'
  end

  desc 'Move legacy card data (spl_no_card, spl_card_active, accept_yc_terms) from metadata into SPL custom fields'
  task backfill_metafields: :environment do
    Spree::Store.find_each { |store| Spl::Metafields.ensure_definitions!(store) }

    SplMetafieldsBackfill.users
    SplMetafieldsBackfill.orders
    SplMetafieldsBackfill.carts

    puts 'SPL metafields backfill complete.'
  end

  desc 'Tag the Discount rows Spree made from legacy SPL adjustments with their Sparta metadata ' \
       '(run after spree:migrate_adjustments_to_typed_rows)'
  task tag_legacy_discounts: :environment do
    stats = Spl::LegacyDiscounts.tag!
    stats.each { |key, value| puts "#{key}: #{value}" }
  end
end

# Spree 5 kept these keys in public_metadata; Spree 6 merged public_metadata
# into `metadata` (ConsolidateMetadataColumns), so they are read from there.
module SplMetafieldsBackfill
  CARD_NUMBER = 'spl_no_card'
  CARD_ACTIVE = 'spl_card_active'
  ACCEPT_TERMS = 'accept_yc_terms'

  USER_KEYS = [CARD_NUMBER, CARD_ACTIVE, ACCEPT_TERMS].freeze
  ORDER_KEYS = [CARD_NUMBER, CARD_ACTIVE].freeze

  USER_CONDITION = <<~SQL.squish
    metadata ->> 'spl_no_card' IS NOT NULL
    OR metadata ->> 'spl_card_active' IS NOT NULL
    OR metadata ->> 'accept_yc_terms' IS NOT NULL
  SQL

  ORDER_CONDITION = <<~SQL.squish
    metadata ->> 'spl_no_card' IS NOT NULL
    OR metadata ->> 'spl_card_active' IS NOT NULL
  SQL

  class << self
    def users
      process(Spree.customer_class, USER_CONDITION, USER_KEYS) do |user, metadata|
        Spl::Metafields.set_card_number(user, metadata[CARD_NUMBER]) if metadata.key?(CARD_NUMBER)
        Spl::Metafields.set_card_active(user, metadata[CARD_ACTIVE]) if metadata.key?(CARD_ACTIVE)
        Spl::Metafields.set_accept_terms(user, metadata[ACCEPT_TERMS]) if metadata.key?(ACCEPT_TERMS)
      end
    end

    def orders
      process(Spree::Order, ORDER_CONDITION, ORDER_KEYS) do |order, metadata|
        Spl::Metafields.set_card_number(order, metadata[CARD_NUMBER]) if metadata.key?(CARD_NUMBER)
        Spl::Metafields.set_card_active(order, metadata[CARD_ACTIVE]) if metadata.key?(CARD_ACTIVE)
      end
    end

    # Carts that were open orders in Spree 5: their values go to custom fields
    # on the order definitions, which Spree copies to the order at checkout.
    def carts
      return unless defined?(::Spree::Cart)

      process(::Spree::Cart, ORDER_CONDITION, ORDER_KEYS) do |cart, metadata|
        Spl::Metafields.set_card_number(cart, metadata[CARD_NUMBER]) if metadata.key?(CARD_NUMBER)
        Spl::Metafields.set_card_active(cart, metadata[CARD_ACTIVE]) if metadata.key?(CARD_ACTIVE)
      end
    end

    private

    def process(klass, condition, keys)
      scope = klass.where(condition)
      puts "#{klass.name}: #{scope.count} records with legacy SPL metadata..."

      scope.find_each do |record|
        metadata = record.metadata.to_h.stringify_keys
        yield(record, metadata)
        # update_column on purpose: dropping the keys must not fire callbacks or touch timestamps.
        record.update_column(:metadata, metadata.except(*keys)) # rubocop:disable Rails/SkipsModelValidations
      end
    end
  end
end
