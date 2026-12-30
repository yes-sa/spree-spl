# frozen_string_literal: true

module SplServiceHelper
  def send_request(url, body, **timeouts)
    Spl::SendRequestService.new(url, body, **timeouts).call
  end

  # Call before a request made with the customer's token.
  def renew_session_if_expiring(user, store)
    Spl::Session.new(user, store).renew_if_expiring
  end

  # Renews the customer's session when SPL has just refused their token.
  # @return [Boolean] whether the request is worth repeating
  def token_refresh_needed(response_body, retry_counter, user, store)
    return false unless Spl::Session.expired_code?(response_body['errorCode'])

    session = Spl::Session.new(user, store)
    return session.renew unless retry_counter.positive?

    # The new token has been refused as well, so another one would not help either.
    session.pause
    false
  end

  # @return the same error, marked with Spl::SessionExpired when that is what happened
  def session_error(error, response_body)
    Spl::Session.expired_code?(response_body['errorCode']) ? error.extend(Spl::SessionExpired) : error
  end
end
