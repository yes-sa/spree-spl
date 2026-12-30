# frozen_string_literal: true

require 'net/http'
require 'json'

module Spl
  class SendRequestService
    # Without timeouts Net::HTTP waits up to 60 seconds.
    def initialize(url, body, open_timeout: nil, read_timeout: nil)
      @url = url
      @body = body
      @open_timeout = open_timeout
      @read_timeout = read_timeout
    end

    def call
      send_request
    end

    private

    def send_request
      http = Net::HTTP.new(@url.host, @url.port)
      http.use_ssl = true
      http.open_timeout = @open_timeout if @open_timeout
      http.read_timeout = @read_timeout if @read_timeout

      request = Net::HTTP::Post.new(@url)
      request['Content-Type'] = 'application/json'
      request.body = @body.to_json
      Rails.logger.debug { "[SPL REQUEST BODY] #{request.body.inspect}" }
      http.request(request)
    end
  end
end
