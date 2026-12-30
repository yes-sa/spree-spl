# frozen_string_literal: true

require 'json'

module Spl
  class LoginAccountService
    class SplLoginAccountError < StandardError; end
    include SplServiceHelper

    def initialize(user, store, params, raw_otp: false, timeouts: {})
      @login_url = URI.parse(Spl::UrlCreatorService.new(store.private_metadata['spl_url']).login)
      @user = user
      @store = store
      @phone_number = user.phone
      @card_number = params.dig('user', 'card_number')
      @otp_code = params.dig('user', 'spl_auth_code')
      @env = Spl::StorePrivateMetadataService.all(store)
      @raw_otp = raw_otp
      @timeouts = timeouts
    end

    def call
      tokens = authenticate
      Spl::CustomerMetadata.merge!(@user, Spl::Session.token_attributes(tokens))
      Spl::Session.new(@user, @store).resume
    end

    # Signs in without storing anything.
    # @return [Hash] accessToken, refreshToken and expires
    def authenticate
      body = prepare_login_body
      response = send_request(@login_url, body, **@timeouts)
      response_body = JSON.parse(response.body)
      Rails.logger.debug { "[SPL RESPONSE BODY] #{response_body.inspect}" }
      raise SplLoginAccountError, response_body if response_body['errorCode'] != '0'

      Spl::OauthTokenService.new(DateTime.current, @store, **oauth_options)
                            .authorization_code_token(response_body.dig('response', 'oauthCode'))
    end

    private

    def prepare_login_body
      {
        context: {
          prgCode: @env['spl_prg_code']
        },
        apiUser: @env['spl_api_user'],
        scope: ['spl_cwp'],
        responseType: 'code',
        login: generate_login,
        password: encrypted_otp,
        method: 'OTP'
      }
    end

    def encrypted_otp
      return @otp_code if @raw_otp

      @otp_code.length == 6 ? Digest::SHA256.hexdigest(@otp_code) : @otp_code
    end

    def generate_login
      @card_number.presence || @phone_number.presence
    end

    def oauth_options
      @timeouts.present? ? { timeouts: @timeouts } : {}
    end
  end
end
