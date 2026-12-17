# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Store API: SPL club account of the customer', type: :request do
  include_context 'API v3 Store authenticated'

  let(:base) { '/api/v3/store/customer' }
  let(:responses) { {} }

  before do
    store.update!(metadata: SplSpecHelpers::SPL_STORE_METADATA.merge('spl_signature_seed' => 'seed'))
    @sparta_calls = []
    stub_request(:post, %r{\Ahttps://spl\.test/}).to_return do |request|
      @sparta_calls << [request.uri.path, JSON.parse(request.body)]
      body = responses.fetch(request.uri.path) { { errorCode: '0', response: {} } }
      body = body.call if body.respond_to?(:call)
      { status: 200, body: body.to_json, headers: { 'Content-Type' => 'application/json' } }
    end
  end

  def sparta_paths
    @sparta_calls.map(&:first)
  end

  def connect_user(card: '5100000000001')
    Spl::Metafields.set_card_number(user, card)
    Spl::Metafields.set_card_active(user, true)
    user.update!(metadata: { 'spl_access_token' => 'AT', 'spl_refresh_token' => 'RT' })
  end

  it_behaves_like 'requires authentication' do
    subject { get "#{base}/loyalty", headers: headers, as: :json }
  end

  describe 'GET /customer/loyalty' do
    it 'returns the club state' do
      connect_user

      get "#{base}/loyalty", headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('card_number' => '5100000000001', 'card_active' => true, 'verona_club' => true,
                                       'connected' => true)
      expect(sparta_paths).to be_empty
    end

    it 'expands the Sparta profile on request' do
      connect_user
      responses['/api/cwp/customer/me'] = { errorCode: '0', response: { mainCard: { no: '5100000000001' } } }

      get "#{base}/loyalty", params: { expand: 'me' }, headers: headers

      expect(json_response['me']).to include('errorCode' => '0')
      expect(json_response['session_expired']).to be(false)
    end
  end

  describe 'PATCH /customer/loyalty' do
    before do
      responses['/api/tx/checkCard'] = { errorCode: '0', response: { card: { status: 'A' } } }
      Spl::Metafields.set_card_number(user, '5100000000001')
    end

    it 'stores a first card without asking Sparta (ValidateCardService needs a card on the customer)' do
      Spl::Metafields.set_card_number(user, nil)

      patch "#{base}/loyalty", params: { spl: { card_number: '5100000000001', card_active: true } }, headers: headers,
                               as: :json

      expect(response).to have_http_status(:ok)
      expect(sparta_paths).to be_empty
      expect(Spl::Metafields.card_number(user)).to eq('5100000000001')
    end

    it 'validates an active card in Sparta and stores it on the customer and the open cart' do
      cart = create(:cart, customer: user, store: store)

      patch "#{base}/loyalty", params: { spl: { card_number: '5100000000001', card_active: true } }, headers: headers,
                               as: :json

      expect(response).to have_http_status(:ok)
      expect(sparta_paths).to eq(['/api/tx/checkCard'])
      expect(Spl::Metafields.card_number(user)).to eq('5100000000001')
      expect(Spl::Metafields.card_active(user)).to be(true)
      expect(Spl::Metafields.card_number(cart)).to eq('5100000000001')
    end

    it 'answers 422 when Sparta rejects the card, keeping the submitted card (Spree 5 profile behaviour)' do
      responses['/api/tx/checkCard'] = { errorCode: '0', response: { card: { status: 'B' } } }

      patch "#{base}/loyalty", params: { user: { spl: { card_number: '5100000000001', card_active: true } } },
                               headers: headers, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']).to include('code' => 'spl_card_invalid')
      expect(Spl::Metafields.card_number(user)).to eq('5100000000001')
    end
  end

  describe 'PATCH /customer/login_code' do
    it 'sends the SMS code and records the consent' do
      patch "#{base}/login_code", params: { user: { phone: '+48500600700', accept_spl_terms: '1' } }, headers: headers,
                                  as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('next_step' => 'connect_loyalty_account', 'phone_e164' => '+48500600700')
      expect(sparta_paths).to eq(['/api/oauth/sendOTP'])
      expect(@sparta_calls.first.last).to include('mobileCountry' => '+48', 'mobile' => '500600700')
      expect(Spl::Metafields.accept_terms(user)).to be(true)
      expect(user.reload.phone).to eq('+48500600700')
    end

    it 'answers 422 without consent or with a bad phone' do
      patch "#{base}/login_code", params: { user: { phone: '123', accept_spl_terms: '0' } }, headers: headers, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']).to include('code' => 'spl_validation_error')
      expect(json_response.dig('error', 'details', 'errors').size).to eq(2)
      expect(sparta_paths).to be_empty
    end
  end

  describe 'PATCH /customer/registration_code' do
    it 'requests the OTP with an anonymous token' do
      responses['/api/oauth/token'] = { errorCode: '0', response: { accessToken: 'ANON' } }

      patch "#{base}/registration_code", params: { user: { phone: '+48500600700', accept_spl_terms: true } },
                                         headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['next_step']).to eq('register_loyalty_account')
      expect(sparta_paths).to eq(['/api/oauth/token', '/api/cwp/customer/requestOTP'])
    end
  end

  describe 'POST /customer/connect_loyalty_account' do
    it 'logs in to Sparta and attaches the main card' do
      user.update!(phone: '+48500600700')
      responses['/api/oauth/login'] = { errorCode: '0', response: { oauthCode: 'OC' } }
      responses['/api/oauth/token'] = { errorCode: '0', response: { accessToken: 'AT', refreshToken: 'RT' } }
      responses['/api/cwp/customer/me'] = { errorCode: '0', response: { mainCard: { no: '5100000000009', status: 'A' } } }

      post "#{base}/connect_loyalty_account", params: { user: { spl_auth_code: '123456' } }, headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(sparta_paths).to eq(['/api/oauth/login', '/api/oauth/token', '/api/cwp/customer/me'])
      expect(json_response).to include('card_number' => '5100000000009', 'connected' => true)
    end

    it 'answers 422 when Sparta refuses the code' do
      responses['/api/oauth/login'] = { errorCode: 'AUTH_FAILED', msg: 'Auth failed' }

      post "#{base}/connect_loyalty_account", params: { user: { spl_auth_code: '000000' } }, headers: headers, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']).to include('code' => 'spl_error')
    end
  end

  describe 'POST /customer/register_loyalty_account' do
    before do
      user.update!(phone: '+48500600700')
      Spl::Metafields.set_accept_terms(user, true)
      responses['/api/oauth/token'] = { errorCode: '0', response: { accessToken: 'AT', refreshToken: 'RT' } }
      responses['/api/oauth/login'] = { errorCode: '0', response: { oauthCode: 'OC' } }
    end

    it 'registers and upgrades the session' do
      responses['/api/cwp/customer/register'] = { errorCode: '0', response: { cardNo: '5100000000002', otpLoginToken: 'OTP' } }

      post "#{base}/register_loyalty_account", params: { user: { spl_auth_code: '123456' } }, headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('card_number' => '5100000000002', 'connected' => true)
    end

    it 'asks for a login code (202) when the session upgrade is not possible' do
      responses['/api/cwp/customer/register'] = { errorCode: '0', response: { cardNo: '5100000000002' } }

      post "#{base}/register_loyalty_account", params: { user: { spl_auth_code: '123456' } }, headers: headers, as: :json

      expect(response).to have_http_status(:accepted)
      expect(json_response['next_step']).to eq('connect_loyalty_account')
      expect(sparta_paths.last).to eq('/api/oauth/sendOTP')
    end
  end

  describe 'GET /customer/loyalty/coupons' do
    it 'lists the active coupons' do
      connect_user
      responses['/api/cwp/coupon/find'] = {
        errorCode: '0', response: [{ code: 'A', used: false }, { code: 'B', used: true }]
      }

      get "#{base}/loyalty/coupons", headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |coupon| coupon['code'] }).to eq(['A'])
      expect(json_response['session_expired']).to be(false)
    end

    it 'reports an expired club session' do
      Spl::Metafields.set_card_number(user, '5100000000001')

      get "#{base}/loyalty/coupons", headers: headers, as: :json

      expect(json_response).to eq('data' => [], 'session_expired' => true)
    end
  end

  describe 'coupons on the cart' do
    let(:cart) { create(:cart_with_line_items, customer: user, store: store) }
    let(:path) { "/api/v3/store/carts/#{cart.prefixed_id}/spl/coupons" }

    before do
      connect_user
      Spl::Metafields.set_card_number(cart, '5100000000001')
      Spl::Metafields.set_card_active(cart, true)
    end

    it 'activates a coupon in Sparta and reprices the cart' do
      with_spl_config(reprice_on_coupon_change: true) do
        post "#{path}/activate", params: { coupon_code: 'CPN' }, headers: headers, as: :json
      end

      expect(response).to have_http_status(:ok)
      expect(sparta_paths).to include('/api/cwp/coupon/activate', '/api/tx/sale')
      expect(cart.reload.metadata['spl_coupon_version']).to eq(1)
    end

    it 'deactivates a coupon' do
      post "#{path}/deactivate", params: { coupon_code: 'CPN' }, headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(sparta_paths.first).to eq('/api/cwp/coupon/deactivate')
    end

    it 'answers 422 with the translated Sparta error' do
      responses['/api/cwp/coupon/activate'] = { errorCode: 'COUPON_EXPIRED', msg: 'COUPON_EXPIRED' }

      post "#{path}/activate", params: { coupon_code: 'CPN' }, headers: headers, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']).to include('code' => 'spl_error')
    end

    it 'lists the coupons of the cart customer' do
      responses['/api/cwp/coupon/find'] = { errorCode: '0', response: [{ code: 'A' }] }

      get path, headers: headers, as: :json

      expect(json_response['data'].map { |coupon| coupon['code'] }).to eq(['A'])
    end
  end
end
