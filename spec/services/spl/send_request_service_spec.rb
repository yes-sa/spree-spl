# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Spl::SendRequestService, type: :service do
  let(:url) { URI.parse('https://spl.test/api/send-otp') }
  let(:body) { { foo: 'bar', nested: { a: 1 } } }

  let(:http) { instance_double(Net::HTTP) }
  let(:response) { instance_double(Net::HTTPResponse) }

  before do
    allow(Rails.logger).to receive(:debug)
  end

  describe '#call' do
    it 'builds a POST request with JSON content-type and sends it over SSL' do
      expect(Net::HTTP).to receive(:new).with(url.host, url.port).and_return(http)
      expect(http).to receive(:use_ssl=).with(true)

      # We want to assert on the actual request object created
      expect(http).to receive(:request) do |request|
        expect(request).to be_a(Net::HTTP::Post)
        expect(request['Content-Type']).to eq('application/json')
        expect(request.body).to eq(body.to_json)
        response
      end.and_return(response)

      result = described_class.new(url, body).call
      expect(result).to eq(response)
    end

    it 'logs the request body with [SPL REQUEST BODY] prefix' do
      allow(Net::HTTP).to receive(:new).and_return(http)
      allow(http).to receive(:use_ssl=)

      expect(Rails.logger).to receive(:debug) do |&block|
        expect(block.call).to eq("[SPL REQUEST BODY] #{body.to_json.inspect}")
      end

      allow(http).to receive(:request).and_return(response)

      described_class.new(url, body).call
    end

    context 'with HTTP timeouts configured' do
      around do |example|
        config = Spree::Spl.config
        previous = [config.http_open_timeout, config.http_read_timeout, config.http_write_timeout]
        config.http_open_timeout = 3
        config.http_read_timeout = 15
        config.http_write_timeout = 5
        example.run
      ensure
        config.http_open_timeout, config.http_read_timeout, config.http_write_timeout = previous
      end

      it 'applies them to the connection' do
        allow(Net::HTTP).to receive(:new).and_return(http)
        allow(http).to receive(:use_ssl=)
        expect(http).to receive(:open_timeout=).with(3)
        expect(http).to receive(:read_timeout=).with(15)
        expect(http).to receive(:write_timeout=).with(5)
        allow(http).to receive(:request).and_return(response)

        described_class.new(url, body).call
      end
    end
  end
end
