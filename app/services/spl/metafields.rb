# frozen_string_literal: true

module Spl
  # Club card state kept as Spree custom fields (Spree 5 "metafields").
  #
  # Keys are unchanged: `spl.card_number` / `spl.card_active` on orders and
  # customers, `consent.accept_spl_terms` on customers. In Spree 6:
  # * definitions belong to a store (`store_id`), so they are looked up and
  #   created for the record's store;
  # * a cart has no definitions of its own: it writes values against the
  #   order definitions and Spree copies them onto the order at checkout;
  # * the customer model is `Spree.customer_class`.
  class Metafields
    CARD_NUMBER = 'spl.card_number'
    CARD_ACTIVE = 'spl.card_active'
    ACCEPT_TERMS = 'consent.accept_spl_terms'

    DEFINITIONS = {
      CARD_NUMBER => { label: 'SPL card number', field_type: 'short_text' },
      CARD_ACTIVE => { label: 'SPL card active', field_type: 'boolean' },
      ACCEPT_TERMS => { label: 'SPL terms accepted', field_type: 'boolean' }
    }.freeze

    class << self
      def card_number(resource)
        read(resource, CARD_NUMBER)
      end

      def card_number?(resource)
        card_number(resource).present?
      end

      def set_card_number(resource, value)
        write(resource, CARD_NUMBER, value.presence&.to_s)
      end

      def card_active(resource)
        read(resource, CARD_ACTIVE)
      end

      def card_active?(resource)
        card_active(resource) == true
      end

      def card_active_set?(resource)
        !card_active(resource).nil?
      end

      def set_card_active(resource, value)
        write(resource, CARD_ACTIVE, value)
      end

      def accept_terms(resource)
        read(resource, ACCEPT_TERMS)
      end

      def accept_terms?(resource)
        accept_terms(resource) == true
      end

      def set_accept_terms(resource, value)
        write(resource, ACCEPT_TERMS, value)
      end

      def user_with_card_number(card_number)
        return if card_number.blank?

        users_with_card_number(card_number).first
      end

      def card_assigned_to_other_user?(card_number, user)
        return false if card_number.blank?

        users_with_card_number(card_number, except: user).exists?
      end

      # Creates the definitions for +store+ (Spree 6 definitions are per store).
      def ensure_definitions!(store = ::Spree::Store.default)
        DEFINITIONS.each_key do |full_key|
          resource_types(full_key).each { |resource_type| definition(resource_type, full_key, store) }
        end
      end

      def resource_types(full_key)
        return [customer_resource_type] if full_key == ACCEPT_TERMS

        [::Spree::Order.custom_field_definition_resource_type, customer_resource_type]
      end

      def customer_resource_type
        ::Spree.customer_class.custom_field_definition_resource_type
      end

      private

      def users_with_card_number(card_number, except: nil)
        scope = ::Spree.customer_class.with_custom_field_key_value(CARD_NUMBER, card_number)
        except&.id ? scope.where.not(id: except.id) : scope
      end

      # `serialize_value`, not `value`: the column is text, so a Boolean reads back as "true".
      def read(resource, full_key)
        custom_field_for(resource, full_key)&.serialize_value
      end

      def custom_field_for(resource, full_key)
        return unless resource.respond_to?(:custom_fields) && resource.persisted?

        namespace, key = full_key.split('.')
        ::Spree::CustomField.joins(:custom_field_definition)
                            .where(resource: resource)
                            .find_by(::Spree::CustomFieldDefinition.table_name => {
                                       namespace: namespace, key: key,
                                       resource_type: resource.class.custom_field_definition_resource_type
                                     })
      end

      def write(resource, full_key, value)
        return if resource.nil?

        record = custom_field_for(resource, full_key)

        if value.nil?
          record&.destroy!
          return
        end

        definition = definition_for(resource, full_key)
        record ||= definition.field_type_class.new(resource: resource, custom_field_definition: definition)
        record.value = value
        record.save! if record.new_record? || record.changed?
      end

      def definition_for(resource, full_key)
        definition(resource.class.custom_field_definition_resource_type, full_key, store_for(resource))
      end

      def store_for(resource)
        resource.try(:store) || ::Spree::Current.store || ::Spree::Store.default
      end

      def definition(resource_type, full_key, store)
        namespace, key = full_key.split('.')
        attributes = DEFINITIONS.fetch(full_key)

        ::Spree::CustomFieldDefinition.find_or_create_by!(
          store_id: store.id,
          resource_type: resource_type,
          namespace: namespace,
          key: key
        ) do |record|
          record.label = attributes[:label]
          record.field_type = attributes[:field_type]
          # Spree 5 `display_on: 'both'`.
          record.storefront_visible = true
        end
      end
    end
  end
end
