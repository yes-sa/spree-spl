# frozen_string_literal: true

require 'yaml'

module Spl
  # Upgrade helper for Spree 5 data (rake spl:tag_legacy_discounts).
  #
  # `spree:migrate_adjustments_to_typed_rows` turns an SPL adjustment (no
  # source, negative amount) into a `Spree::Discount` of kind `manual`, but
  # drops the gem's `preferences` column, and flags the order
  # `typed_adjustments_frozen: totals_do_not_reconcile` because it compares
  # `discount_total` (5.x promo_total, SPL included) with promotion rows only.
  #
  # For every legacy adjustment whose preferences say `external_source_type:
  # SPL`, this finds the manual row Spree made from it (same order, line item
  # or fulfillment, label and amount, not yet tagged) and writes the Sparta
  # metadata. Then it lifts the frozen flag where SPL rows explain the gap.
  # Read-only on `spree_adjustments`; idempotent.
  module LegacyDiscounts
    FROZEN_KEY = 'typed_adjustments_frozen'
    FROZEN_AT_KEY = 'typed_adjustments_frozen_at'
    NOT_RECONCILED = 'totals_do_not_reconcile'

    module_function

    def legacy_model
      @legacy_model ||= Class.new(ActiveRecord::Base) { self.table_name = 'spree_adjustments' }
    end

    # @return [Hash{Symbol => Integer}]
    def tag!
      stats = Hash.new(0)
      unless legacy_model.table_exists? && legacy_model.column_names.include?('preferences')
        stats[:skipped_no_legacy_table] = 1
        return stats
      end

      order_ids = Set.new
      legacy_model.where('preferences LIKE ?', "%:external_source_type: #{Discounts::SOURCE_TYPE}%").find_each do |row|
        preferences = parse(row.preferences)
        next stats[:skipped_not_spl] += 1 unless preferences['external_source_type'] == Discounts::SOURCE_TYPE

        discount = match(row)
        next stats[:unmatched] += 1 unless discount

        discount.update_columns(metadata: discount.metadata.to_h.merge( # rubocop:disable Rails/SkipsModelValidations
                                  'external_source_type' => Discounts::SOURCE_TYPE,
                                  'external_name' => preferences['external_name'],
                                  'trade_agreement_number' => preferences['trade_agreement_number']
                                ))
        order_ids << row.order_id
        stats[:tagged] += 1
      end

      order_ids.each { |order_id| stats[:unfrozen] += 1 if unfreeze(order_id) }
      stats
    end

    def parse(text)
      return {} if text.blank?

      hash = YAML.safe_load(text, permitted_classes: [Symbol, ActiveSupport::HashWithIndifferentAccess]) || {}
      hash.to_h.transform_keys(&:to_s)
    rescue Psych::Exception
      {}
    end

    def match(row)
      scope = ::Spree::Discount.where(order_id: row.order_id, kind: Discounts::KIND, label: row.label.to_s.presence || 'Discount')
                               .where(amount: [row.amount.to_d, 0].min)
      scope = case row.adjustable_type
              when 'Spree::LineItem' then scope.where(line_item_id: row.adjustable_id)
              when 'Spree::Shipment', 'Spree::Fulfillment' then scope.where(fulfillment_id: row.adjustable_id)
              else return nil
              end
      table = ::Spree::Discount.arel_table
      untagged = Arel::Nodes::InfixOperation.new('->>', table[:metadata], Arel::Nodes.build_quoted('external_source_type')).eq(nil)
      scope.where(untagged).order(:id).first
    end

    # Clears the frozen flag Spree set only because SPL rows were not counted.
    def unfreeze(order_id)
      order = ::Spree::Order.unscoped.find_by(id: order_id)
      return false unless order && order.metadata.to_h[FROZEN_KEY] == NOT_RECONCILED

      promo = ::Spree::Discount.where(order_id: order.id, kind: 'promotion').sum(:amount)
      spl = Discounts.scope(::Spree::Discount.where(order_id: order.id)).sum(:amount)
      return false if (promo + spl - order.discount_total.to_d).abs > 0.01

      order.update_columns(metadata: order.metadata.to_h.except(FROZEN_KEY, FROZEN_AT_KEY)) # rubocop:disable Rails/SkipsModelValidations
      true
    end
  end
end
