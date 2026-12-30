# frozen_string_literal: true

require 'json'

module Spl
  # Gets a one-time code for a customer without sending an SMS. SPL trusts us to have identified the
  # customer, so call it only through Spl::Session, which checks that the card is theirs.
  class GetOtpService
    class SplGetOtpError < StandardError; end
    include SplServiceHelper

    def initialize(card_number, store, timeouts: {})
      @card_number = card_number
      @env = Spl::StorePrivateMetadataService.all(store)
      @url = URI.parse(Spl::UrlCreatorService.new(@env['spl_url']).get_otp)
      @timeouts = timeouts
    end

    # @return [String] SHA256 of the code, ready to be sent as the login password
    def call
      response_body = JSON.parse(send_request(@url, body, **@timeouts).body)
      raise SplGetOtpError, response_body['errorCode'].to_s if response_body['errorCode'] != '0'

      response_body.dig('response', 'authCode').presence || raise(SplGetOtpError, 'EMPTY_AUTH_CODE')
    end

    private

    # Without context.prgCode SPL answers PERSON_NOT_FOUND; its documentation does not mention it.
    def body
      date = DateTime.current.to_i * 1000
      {
        context: { prgCode: @env['spl_prg_code'] },
        apiUser: @env['spl_api_user'],
        apiToken: @env['spl_api_token'],
        date: date,
        login: @card_number,
        signature: Spl::ClientSignatureService.new(date, @env['spl_api_token'], @env['spl_signature_seed']).call
      }
    end
  end
end
