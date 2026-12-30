# frozen_string_literal: true

module Spl
  # The card number SPL itself returned for a customer who signed in with an SMS code.
  #
  # It is signed and bound to the account, because Spree's Store API lets customers write their own
  # `metadata`, which is the private metadata column. A number put there by hand must never be enough
  # to open someone else's club account through getOTP.
  module VerifiedCard
    KEY = 'spl_verified_card'

    module_function

    def remember(user, card_number)
      return if card_number.blank? || number(user) == card_number.to_s

      CustomerMetadata.merge!(user, KEY => verifier.generate([user.id.to_s, card_number.to_s]))
    end

    def number(user)
      user_id, card_number = verifier.verified(user.private_metadata&.dig(KEY).to_s)
      card_number if user_id.present? && user_id == user.id.to_s
    end

    def verifier
      Rails.application.message_verifier('spl/verified_card')
    end
  end
end
