# frozen_string_literal: true

module Spl
  # Club data of a customer read from Sparta, cached like the Spree 5 host
  # (`Spree::User#spl_coupons` 1 minute per store, `#spl_data` 30 seconds).
  module CustomerData
    class UnauthorizedError < StandardError; end

    module_function

    def verona_club?(customer)
      ::Spl::Metafields.card_number?(customer)
    end

    def connected?(customer)
      customer&.metadata.to_h.stringify_keys['spl_access_token'].present?
    end

    def coupons(customer, store)
      raise UnauthorizedError unless connected?(customer)

      Rails.cache.fetch("user_#{customer.id}_spl_coupons_store_#{store.id}", expires_in: 1.minute, skip_nil: true) do
        ::Spl::Coupons::GetCouponsService.new(customer, store).call
      rescue StandardError => e
        unauthorized_or_nil(e, customer, 'Coupons')
      end
    end

    def me(customer, store)
      raise UnauthorizedError unless connected?(customer)

      Rails.cache.fetch("user_#{customer.id}_spl_data", expires_in: 30.seconds, skip_nil: true) do
        ::Spl::MeService.new(customer, store).call
      rescue StandardError => e
        unauthorized_or_nil(e, customer, 'Me')
      end
    end

    # Spree 5 host `fetch_spl_coupons_safely`: [coupons, session_expired].
    def coupons_safely(customer, store)
      return [[], false] unless verona_club?(customer)

      [coupons(customer, store), false]
    rescue UnauthorizedError
      [[], true]
    end

    def me_safely(customer, store)
      return [nil, false] unless verona_club?(customer)

      [me(customer, store), false]
    rescue UnauthorizedError
      [nil, true]
    end

    def clear_cache(customer)
      Rails.cache.delete("user_#{customer.id}_spl_data")
      Rails.cache.delete("user_#{customer.id}_spl_coupons")
    end

    def unauthorized_or_nil(error, customer, what)
      msg = error.message.to_s
      Rails.logger.error "[SPL] #{what} fetch error for user #{customer.id}: #{msg}"
      raise UnauthorizedError if msg.include?('Not authorized') || msg.include?('NOT_AUTHORIZED')

      nil
    end
  end
end
