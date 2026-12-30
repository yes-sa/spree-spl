# frozen_string_literal: true

module Spl
  # Keeps the customer's club session alive: exchanges the refresh token and, when SPL refuses it,
  # signs the customer in again with getOTP.
  #
  # getOTP opens a club account without the customer's part, so it needs all of these:
  # * the store has `spl_get_otp_enabled` in its private metadata (SPL grants the privilege per API user),
  # * the customer has confirmed the card with an SMS code before (Spl::VerifiedCard),
  # * that card is still the one on the account.
  class Session
    EXPIRED_CODES = %w[TOKEN_EXPIRED NOT_AUTHORIZED].freeze
    RENEW_BEFORE = 5.minutes
    PAUSE_AFTER_REFUSAL = 10.minutes
    PAUSE_AFTER_OUTAGE = 1.minute
    # The customer's row stays locked during these calls.
    TIMEOUTS = { open_timeout: 2, read_timeout: 5 }.freeze

    class << self
      def expired_code?(error_code)
        EXPIRED_CODES.include?(error_code)
      end

      def token_attributes(tokens)
        {
          'spl_access_token' => tokens['accessToken'],
          'spl_refresh_token' => tokens['refreshToken'],
          'spl_token_expires_at' => tokens['expires']
        }
      end
    end

    def initialize(user, store)
      @user = user
      @store = store
    end

    # Before a call: a failure is not a problem yet, the old token may still work.
    def renew_if_expiring
      renew if expiring?
    rescue StandardError => e
      Rails.logger.warn "[SPL] Early session renewal failed for user #{@user.id}: #{e.class}"
    end

    # @return [Boolean] whether the customer has a token worth trying again
    def renew
      return false if paused?

      refused_token = access_token(@user.private_metadata)
      CustomerMetadata.synchronize(@user) { |current| renewed?(current, refused_token) }
    rescue StandardError
      pause(PAUSE_AFTER_OUTAGE)
      raise
    end

    def pause(duration = PAUSE_AFTER_REFUSAL)
      Rails.cache.write(pause_key, true, expires_in: duration)
    end

    def resume
      Rails.cache.delete(pause_key)
    end

    private

    def renewed?(current, refused_token)
      if access_token(current).present? && access_token(current) != refused_token
        CustomerMetadata.write(@user, current)
        return true
      end
      # A request that waited for the lock must not repeat what has just been refused.
      return false if paused?

      tokens = refreshed_tokens(current) || recovered_tokens
      if tokens.blank?
        pause
        return false
      end

      CustomerMetadata.write(@user, current, self.class.token_attributes(tokens))
      true
    end

    def refreshed_tokens(current)
      refresh_token = current['spl_refresh_token']
      return if refresh_token.blank?

      usable(Spl::OauthTokenService.new(DateTime.current, @store, timeouts: TIMEOUTS).refresh_token(refresh_token))
    rescue Spl::OauthTokenService::OauthTokenError
      Rails.logger.info "[SPL] Refresh token refused for user #{@user.id}"
      nil
    end

    def recovered_tokens
      card_number = recoverable_card_number
      return if card_number.blank?

      code = Spl::GetOtpService.new(card_number, @store, timeouts: TIMEOUTS).call
      params = { 'user' => { 'card_number' => card_number, 'spl_auth_code' => code } }
      usable(Spl::LoginAccountService.new(@user, @store, params, raw_otp: true, timeouts: TIMEOUTS).authenticate)
    rescue Spl::GetOtpService::SplGetOtpError => e
      Rails.logger.warn "[SPL] getOTP refused for user #{@user.id}: #{e.message}"
      nil
    rescue Spl::LoginAccountService::SplLoginAccountError, Spl::OauthTokenService::OauthTokenError => e
      Rails.logger.warn "[SPL] Sign-in with getOTP failed for user #{@user.id}: #{e.class}"
      nil
    end

    def recoverable_card_number
      enabled = Spl::StorePrivateMetadataService.fetch(@store, 'spl_get_otp_enabled')
      return unless ActiveModel::Type::Boolean.new.cast(enabled)

      card_number = Spl::VerifiedCard.number(@user)
      card_number if card_number.present? && card_number == Spl::Metafields.card_number(@user)
    end

    def usable(tokens)
      tokens if tokens&.dig('accessToken').present?
    end

    def access_token(metadata)
      metadata&.dig('spl_access_token')
    end

    # `expires` is in milliseconds, although SPL's documentation says microseconds.
    def expiring?
      expires_at = @user.private_metadata&.dig('spl_token_expires_at').to_i
      expires_at.positive? && expires_at <= RENEW_BEFORE.from_now.to_i * 1000
    end

    def paused?
      Rails.cache.exist?(pause_key)
    end

    def pause_key
      "user_#{@user.id}_spl_session_renewal_paused"
    end
  end
end
