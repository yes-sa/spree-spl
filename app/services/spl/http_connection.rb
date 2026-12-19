# frozen_string_literal: true

require 'net/http'

module Spl
  # The Net::HTTP connection every Sparta call uses: SSL plus the timeouts of
  # Spree::Spl.config (http_open_timeout / http_read_timeout / http_write_timeout).
  # Unset timeouts keep Net::HTTP's defaults (60 s), the historical behaviour.
  module HttpConnection
    module_function

    def build(uri)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      config = ::Spree::Spl.config
      http.open_timeout = config.http_open_timeout if config.http_open_timeout
      http.read_timeout = config.http_read_timeout if config.http_read_timeout
      http.write_timeout = config.http_write_timeout if config.http_write_timeout
      http
    end
  end
end
