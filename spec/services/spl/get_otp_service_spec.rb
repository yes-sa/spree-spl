# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Spl::GetOtpService, type: :service do
  subject(:service) { described_class.new('5100000000001', store) }

  let(:url) { 'https://api.example.test/api/oauth/getOTP' }
  let(:store) do
    create(:store, default_country: create(:country), private_metadata: {
             'spl_url' => 'https://api.example.test', 'spl_prg_code' => 'PRG', 'spl_api_user' => 'api-user',
             'spl_api_token' => 'api-token', 'spl_signature_seed' => 'seed'
           })
  end

  def answer(body)
    stub_request(:post, url).to_return(status: 200, body: body.to_json)
  end

  it 'returns the code SPL gives for the card, without any customer input' do
    request = answer('errorCode' => '0', 'response' => { 'cardNo' => '5100000000001', 'authCode' => 'hashed-code' })

    expect(service.call).to eq('hashed-code')
    expect(request).to have_been_requested
  end

  # SPL answers PERSON_NOT_FOUND for an existing card when the programme code is missing.
  it 'sends the programme code, the card and a signature' do
    answer('errorCode' => '0', 'response' => { 'authCode' => 'hashed-code' })

    service.call

    expect(WebMock).to(have_requested(:post, url).with do |request|
      body = JSON.parse(request.body)
      signature = Digest::SHA256.hexdigest("api-tokenseed#{body['date']}")
      body['context'] == { 'prgCode' => 'PRG' } && body['login'] == '5100000000001' &&
        body['apiUser'] == 'api-user' && body['signature'] == signature
    end)
  end

  it 'raises with the error code only, so neither the card nor the message reaches the logs' do
    answer('errorCode' => 'NOT_AUTHORIZED', 'msg' => 'No access for 5100000000001')

    expect { service.call }.to raise_error(described_class::SplGetOtpError, 'NOT_AUTHORIZED')
  end

  it 'treats a success without a code as a failure' do
    answer('errorCode' => '0', 'response' => {})

    expect { service.call }.to raise_error(described_class::SplGetOtpError, 'EMPTY_AUTH_CODE')
  end
end
