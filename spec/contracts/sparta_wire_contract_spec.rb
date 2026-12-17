# frozen_string_literal: true

require 'rails_helper'

# Pins the exact bytes sent to Sparta (SPL) for every call the gem makes
# (owner ruling D9: message contracts stay byte-identical). The payload code is
# the 3.2.0 code with only `private_metadata` read as `metadata` (Spree 6
# consolidated the columns) and `Variant#price` read as `amount_in(default
# store currency)`; these literals were checked against that code. Any change
# here is a change to the Sparta contract and needs the owner's sign-off.
RSpec.describe 'Sparta wire contract' do
  let(:store) { Spree::Store.default || create(:store, default: true) }
  let(:requests) { [] }
  let(:uuid) { '00000000-0000-4000-8000-000000000001' }

  let(:sparta_responses) do
    {
      '/api/oauth/token' => { errorCode: '0', response: { accessToken: 'AT', refreshToken: 'RT' } },
      '/api/oauth/login' => { errorCode: '0', response: { oauthCode: 'OC' } },
      '/api/cwp/customer/register' => { errorCode: '0', response: { cardNo: '5100000000001', otpLoginToken: 'OTPTOKEN' } },
      '/api/tx/checkCard' => { errorCode: '0', response: { card: { status: 'A' } } },
      '/api/tx/find' => {
        errorCode: '0',
        response: [{ date: '2026-01-10T08:00:00Z', cardNo: '5100000000001', basket: [{ pos: 1, amountGross: 10.0 }],
                     coupons: [{ code: 'C1' }] }]
      }
    }
  end

  before do
    travel_to Time.utc(2026, 1, 15, 10, 0, 0)
    store.update!(metadata: SplSpecHelpers::SPL_STORE_METADATA.merge(
      'spl_signature_seed' => 'seed', 'spl_refund_mode' => 'rmode', 'spl_update_status_mode' => 'umode'
    ))

    stub_request(:post, %r{\Ahttps://spl\.test/}).to_return do |request|
      requests << [request.uri.path, request.body]
      body = sparta_responses.fetch(request.uri.path, { errorCode: '0', response: [] })
      { status: 200, body: body.to_json, headers: { 'Content-Type' => 'application/json' } }
    end
  end

  def sent(path = nil)
    path ? requests.select { |p, _| p == path }.map(&:last) : requests
  end

  let(:anonymous_token_body) do
    '{"context":{"prgCode":"PRG"},"apiUser":"user","apiToken":"token",' \
      '"signature":"7eaf4eb7f21d6cc6830e75ffa082c61fe3d194e866cd46baafbb3395185d3f84",' \
      '"date":1768471200000,"grantType":"signature"}'
  end
  let(:authorization_code_body) do
    '{"context":{"prgCode":"PRG"},"apiUser":"user","apiToken":"token","oauthCode":"OC","grantType":"authorization_code"}'
  end

  describe '/api/tx/sale (Spl::SpartaLoyaltyService)' do
    let(:product) { create(:product) }
    let(:variant) { create(:variant, product: product, sku: 'BS49252-BZ020-PSA000-000', price: 10, compare_at_price: 20) }
    let(:cart) { create(:cart, store: store) }
    let(:line_item) { create(:line_item, cart: cart, order: nil, variant: variant, quantity: 2, price: 10) }

    it 'sends the check-only basket with coupons' do
      Spl::SpartaLoyaltyService.new('TOKEN123', '5100000000001', [line_item], DateTime.current, [product.reload], true,
                                    store, coupons: [' C1 ']).call

      expect(sent).to eq([[
                           '/api/tx/sale',
                           '{"ver":4,"apiUser":"user","apiToken":"token","partnerCode":"partner","placeCode":"place","mode":"mode",' \
                           '"date":1768471200000,"no":"TOKEN123","orderNo":"TOKEN123","reverse":false,"pending":true,"checkOnly":true,' \
                           '"cardNo":"5100000000001","basket":[{"pos":' + line_item.id.to_s + ',"quantity":2,' \
                                                                                              '"productCode":"BS49252-BZ020-PSA000-000","amountGross":10.0,"notPromoted":true}],' \
                                                                                              '"signature":"ce8af104a90b6f3386a99dbdad527b41dd2d1e8d8e3852056f3c0bc3cdeb2270","coupons":["C1"]}'
                         ]])
    end

    it 'sends the final sale with the delivery line' do
      with_spl_config(shipping_product_code: 'SHIP') do
        Spl::SpartaLoyaltyService.new('TOKEN123-1', '5100000000001', [line_item], DateTime.current, [product.reload],
                                      false, store, shipping_amount: 12.5).call
      end

      expect(sent('/api/tx/sale')).to eq([
                                           '{"ver":4,"apiUser":"user","apiToken":"token","partnerCode":"partner","placeCode":"place","mode":"mode",' \
                                           '"date":1768471200000,"no":"TOKEN123-1","orderNo":"TOKEN123-1","reverse":false,"pending":true,"checkOnly":false,' \
                                           '"cardNo":"5100000000001","basket":[{"pos":' + line_item.id.to_s + ',"quantity":2,' \
                                                                                                              '"productCode":"BS49252-BZ020-PSA000-000","amountGross":10.0,"notPromoted":true},' \
                                                                                                              '{"pos":-1,"quantity":1,"productCode":"SHIP","amountGross":12.5,"notPromoted":false}],' \
                                                                                                              '"signature":"0fba28c59ae18ffbd976bac6757836adcc96989ab2805bb0739016af9e79bc18"}'
                                         ])
    end

    it 'signs sha256(sha256(partner place date no checkOnly card) + posKey)' do
      Spl::SpartaLoyaltyService.new('TOKEN123', '5100000000001', [line_item], DateTime.current, [product], true, store).call

      inner = Digest::SHA256.hexdigest('partnerplace1768471200000TOKEN12315100000000001')
      expect(JSON.parse(sent.first.last)['signature']).to eq(Digest::SHA256.hexdigest("#{inner}poskey"))
    end
  end

  describe 'customer calls' do
    let(:user) { create(:user, phone: '+48500600700', first_name: 'Jan', last_name: 'Test', email: 'jan@example.com') }

    before do
      Spl::Metafields.set_card_number(user, '5100000000001')
      Spl::Metafields.set_accept_terms(user, true)
    end

    it '/api/tx/checkCard (Spl::ValidateCardService)' do
      allow(SecureRandom).to receive(:uuid).and_return(uuid)

      Spl::ValidateCardService.new('5100000000001', user, store).call

      expect(sent).to eq([[
                           '/api/tx/checkCard',
                           '{"ver":4,"requestId":"00000000-0000-4000-8000-000000000001","apiUser":"user","apiToken":"token",' \
                           '"partnerCode":"partner","placeCode":"place","date":1768471200000,"cardNo":"5100000000001",' \
                           '"signature":"03663a26efd5ccd0e08bc395e2844b2c06e1ddb13999731e2e4ea68cf8b1f599","extendedPersonalInfo":true}'
                         ]])
    end

    it '/api/oauth/token, all three grants (Spl::OauthTokenService)' do
      service = Spl::OauthTokenService.new(DateTime.current, store)
      service.annonymus_token
      service.authorization_code_token('OC')
      service.refresh_token('RT0')

      expect(sent('/api/oauth/token')).to eq([
                                               anonymous_token_body,
                                               authorization_code_body,
                                               '{"context":{"prgCode":"PRG"},"apiUser":"user","apiToken":"token","refreshToken":"RT0","grantType":"refresh_token"}'
                                             ])
    end

    it '/api/oauth/login then the token exchange (Spl::LoginAccountService)' do
      Spl::LoginAccountService.new(user, store, { 'user' => { 'spl_auth_code' => '123456', 'card_number' => '' } }).call

      expect(sent).to eq([
                           ['/api/oauth/login',
                            '{"context":{"prgCode":"PRG"},"apiUser":"user","scope":["spl_cwp"],"responseType":"code",' \
                            '"login":"+48500600700","password":"8d969eef6ecad3c29a3a629280e686cf0c3f5d5a86aff3ca12020c923adc6c92",' \
                            '"method":"OTP"}'],
                           ['/api/oauth/token', authorization_code_body]
                         ])
      expect(user.reload.metadata).to include('spl_access_token' => 'AT', 'spl_refresh_token' => 'RT')
    end

    it '/api/cwp/customer/register and the session upgrade (Spl::RegisterAccountService)' do
      Spl::RegisterAccountService.new(user, store, 'AUTHCODE').call

      expect(sent).to eq([
                           ['/api/oauth/token', anonymous_token_body],
                           ['/api/cwp/customer/register',
                            '{"context":{"oauthToken":"AT","prgCode":"PRG"},"person":{"firstName":"Jan","lastName":"Test",' \
                            '"email":"jan@example.com","mobileCountry":"+48","mobile":"500600700",' \
                            '"permissions":{"processData":true,"operationalSms":true}},"authCode":"AUTHCODE",' \
                            '"partnerCode":"partner","placeCode":"place"}'],
                           ['/api/oauth/login',
                            '{"context":{"prgCode":"PRG"},"apiUser":"user","scope":["spl_cwp"],"responseType":"code",' \
                            '"login":"5100000000001","password":"OTPTOKEN","method":"OTP"}'],
                           ['/api/oauth/token', authorization_code_body]
                         ])
    end

    it '/api/cwp/customer/requestOTP by SMS and by e-mail (Spl::RequestOtpService)' do
      Spl::RequestOtpService.new(DateTime.current, store, { mobile_country: '+48', phone_number: '500600700' }).call
      Spl::RequestOtpService.new(DateTime.current, store, { email: 'jan@example.com' }).call

      expect(sent).to eq([
                           ['/api/oauth/token', anonymous_token_body],
                           ['/api/cwp/customer/requestOTP',
                            '{"context":{"oauthToken":"AT","prgCode":"PRG"},"channel":"S","mobileCountry":"+48","mobile":"500600700"}'],
                           ['/api/oauth/token', anonymous_token_body],
                           ['/api/cwp/customer/requestOTP',
                            '{"context":{"oauthToken":"AT","prgCode":"PRG"},"channel":"E","email":"jan@example.com"}']
                         ])
    end

    it '/api/oauth/sendOTP (Spl::SendOtpService)' do
      Spl::SendOtpService.new(DateTime.current, '+48', '500600700', store).call

      expect(sent).to eq([[
                           '/api/oauth/sendOTP',
                           '{"context":{"prgCode":"PRG"},"apiUser":"user","apiToken":"token","signatureSeed":"seed",' \
                           '"date":1768471200000,"mobileCountry":"+48","mobile":"500600700",' \
                           '"signature":"7eaf4eb7f21d6cc6830e75ffa082c61fe3d194e866cd46baafbb3395185d3f84"}'
                         ]])
    end

    context 'with a logged-in loyalty session' do
      before { user.update!(metadata: { 'spl_access_token' => 'AT', 'spl_refresh_token' => 'RT' }) }

      it '/api/cwp/customer/me (Spl::MeService)' do
        Spl::MeService.new(user, store).call

        expect(sent).to eq([['/api/cwp/customer/me', '{"context":{"prgCode":"PRG","oauthToken":"AT"}}']])
      end

      it '/api/cwp/coupon/find, activate, deactivate (Spl::Coupons::*)' do
        Spl::Coupons::GetCouponsService.new(user, store).call
        Spl::Coupons::ActivateCouponService.new(user, store, 'CPN').call
        Spl::Coupons::DeactivateCouponService.new(user, store, 'CPN').call

        expect(sent).to eq([
                             ['/api/cwp/coupon/find', '{"context":{"prgCode":"PRG","oauthToken":"AT"},"withArchival":true}'],
                             ['/api/cwp/coupon/activate', '{"context":{"prgCode":"PRG","oauthToken":"AT"},"couponCode":"CPN"}'],
                             ['/api/cwp/coupon/deactivate', '{"context":{"prgCode":"PRG","oauthToken":"AT"},"couponCode":"CPN"}']
                           ])
      end
    end
  end

  describe 'UpdateSpartaStateJob' do
    let(:find_body) do
      '{"ver":3,"apiUser":"user","apiToken":"token","partnerCode":"partner","placeCode":"place",' \
        '"requestDate":1768471200000,"no":"TOKEN123","prgCode":"PRG","orderNo":"TOKEN123",' \
        '"signature":"a12881bb7c7a43f9c44f2c84501b0f906280c0f381fa7767100efdb08e81d9ce"}'
    end

    it "'D': /api/tx/find then the final /api/tx/sale" do
      UpdateSpartaStateJob.perform_now('TOKEN123', 'D', 'R123', store)

      expect(sent).to eq([
                           ['/api/tx/find', find_body],
                           ['/api/tx/sale',
                            '{"ver":4,"apiUser":"user","apiToken":"token","partnerCode":"partner","placeCode":"place","mode":"umode",' \
                            '"pending":false,"date":1768032000000,"no":"TOKEN123","cardNo":"5100000000001","documentNo":"R123",' \
                            '"basket":[{"pos":1,"amountGross":10.0}],"coupons":["C1"],' \
                            '"signature":"f56ba8eb227096297d5a5ebc57b8d9a88e643b632389c3eaf36b058f3d7c2014"}']
                         ])
    end

    it "'C': /api/tx/find then /api/tx/saleRefund" do
      allow(SecureRandom).to receive(:uuid).and_return(uuid)

      UpdateSpartaStateJob.perform_now('TOKEN123', 'C', 'R123', store)

      expect(sent).to eq([
                           ['/api/tx/find', find_body],
                           ['/api/tx/saleRefund',
                            '{"ver":4,"prgCode":"PRG","apiUser":"user","apiToken":"token","mode":"rmode","partnerCode":"partner",' \
                            '"placeCode":"place","relPartnerCode":"partner","relPlaceCode":"place","relDate":1768032000000,' \
                            '"relNo":"TOKEN123","date":1768032000000,"orderNo":"00000000-0000-4000-8000-000000000001",' \
                            '"no":"00000000-0000-4000-8000-000000000001","cardNo":"5100000000001",' \
                            '"basket":[{"pos":1,"amountGross":10.0}],' \
                            '"signature":"6e23471fe3b818a996170ba30e303c55c09d72540b3f394d8e6995ee74a1f22b"}']
                         ])
    end
  end
end
