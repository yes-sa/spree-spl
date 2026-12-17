# frozen_string_literal: true

module Spl
  # SPL (Sparta) discounts as Spree 6 typed rows.
  #
  # Spree 5 kept them as adjustments with `preferences[:external_source_type] = 'SPL'`.
  # Spree 6 has no adjustments: each SPL discount is a `Spree::Discount` of kind
  # `manual` on a line item (or on a fulfillment for the Sparta delivery line),
  # owned by the cart before checkout and by the order after it, with the Sparta
  # provenance in `metadata`. Manual rows are never touched by the promotion
  # engine, so they live until the next Sparta answer replaces them — like the
  # adjustments did. See docs/SPREE6.md §2.
  module Discounts
    SOURCE_TYPE = 'SPL'
    KIND = 'manual'

    module_function

    # @param relation [ActiveRecord::Relation<Spree::Discount>, #discounts]
    # @return [ActiveRecord::Relation<Spree::Discount>]
    def scope(relation = ::Spree::Discount.all)
      relation = relation.discounts if relation.respond_to?(:discounts)
      table = ::Spree::Discount.arel_table
      relation.where(kind: KIND).where(
        Arel::Nodes::InfixOperation.new('->>', table[:metadata], Arel::Nodes.build_quoted('external_source_type'))
          .eq(SOURCE_TYPE)
      )
    end

    # Manual rows whose `metadata['external_source_type']` is one of +sources+.
    # @return [ActiveRecord::Relation<Spree::Discount>]
    def with_external_sources(owner, sources)
      table = ::Spree::Discount.arel_table
      ::Spree::Discount.where(owner_key(owner) => owner.id, kind: KIND).where(
        Arel::Nodes::InfixOperation.new('->>', table[:metadata], Arel::Nodes.build_quoted('external_source_type'))
          .in(Array(sources).map(&:to_s))
      )
    end

    def spl?(discount)
      return false unless discount

      discount.kind == KIND && metadata_of(discount)['external_source_type'] == SOURCE_TYPE
    end

    def external_source_type(discount) = metadata_of(discount)['external_source_type']
    def external_name(discount) = metadata_of(discount)['external_name']
    def trade_agreement_number(discount) = metadata_of(discount)['trade_agreement_number']

    # @param owner [Spree::Cart, Spree::Order]
    def for_owner(owner)
      scope(::Spree::Discount.where(owner_key(owner) => owner.id))
    end

    def for_line_item(line_item)
      scope(::Spree::Discount.where(line_item_id: line_item.id))
    end

    def for_fulfillment(fulfillment)
      scope(::Spree::Discount.where(fulfillment_id: fulfillment.id))
    end

    def for_adjustable(adjustable)
      adjustable.is_a?(::Spree::LineItem) ? for_line_item(adjustable) : for_fulfillment(adjustable)
    end

    def any_on_line_items?(owner)
      for_owner(owner).where.not(line_item_id: nil).exists?
    end

    # Writes one SPL discount row. Mirrors the legacy non-bang
    # `adjustments.create`: an invalid row (blank label, positive amount) is
    # returned unsaved instead of raising.
    #
    # @return [Spree::Discount]
    def create(adjustable, amount:, label:, external_name:, trade_agreement_number:)
      owner = adjustable.owner
      attributes = {
        kind: KIND,
        amount: amount,
        label: label,
        metadata: {
          'external_source_type' => SOURCE_TYPE,
          'external_name' => external_name,
          'trade_agreement_number' => trade_agreement_number
        }
      }
      attributes[adjustable.is_a?(::Spree::LineItem) ? :line_item : :fulfillment] = adjustable
      attributes[owner_key(owner).to_s.delete_suffix('_id').to_sym] = owner
      ::Spree::Discount.create(attributes)
    end

    def owner_key(owner)
      owner.is_a?(::Spree::Cart) ? :cart_id : :order_id
    end

    def metadata_of(discount)
      (discount.metadata || {}).to_h.stringify_keys
    end
  end
end
