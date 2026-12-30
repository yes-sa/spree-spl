# frozen_string_literal: true

require 'rails_helper'

# What every customer-facing SPL call does when the club session is gone.
RSpec.describe 'SPL calls with an expired session', type: :service do
  let(:base) { 'https://api.example.test/api' }
  let(:store) do
    create(:store, default_country: create(:country), private_metadata: {
             'spl_url' => 'https://api.example.test', 'spl_prg_code' => 'PRG', 'spl_api_user' => 'api-user',
             'spl_api_token' => 'api-token', 'spl_signature_seed' => 'seed'
           })
  end
  let(:user) { create(:user, private_metadata: { 'spl_access_token' => 'old', 'spl_refresh_token' => 'refresh' }) }
  let(:new_tokens) { { 'errorCode' => '0', 'response' => { 'accessToken' => 'new', 'refreshToken' => 'new-refresh' } } }

  def answer(path, *bodies)
    stub_request(:post, "#{base}/#{path}").to_return(*bodies.map { |body| { status: 200, body: body.to_json } })
  end

  {
    'MeService' => ['cwp/customer/me', ->(user, store) { Spl::MeService.new(user, store) }],
    'GetCouponsService' => ['cwp/coupon/find', ->(user, store) { Spl::Coupons::GetCouponsService.new(user, store) }],
    'ActivateCouponService' => ['cwp/coupon/activate',
                                ->(user, store) { Spl::Coupons::ActivateCouponService.new(user, store, 'C') }],
    'DeactivateCouponService' => ['cwp/coupon/deactivate',
                                  ->(user, store) { Spl::Coupons::DeactivateCouponService.new(user, store, 'C') }]
  }.each do |name, (path, build)|
    describe name do
      let(:service) { build.call(user, store) }

      %w[TOKEN_EXPIRED NOT_AUTHORIZED].each do |code|
        it "renews the session and repeats the call after #{code}" do
          call = answer(path, { 'errorCode' => code }, { 'errorCode' => '0', 'response' => {} })
          answer('oauth/token', new_tokens)

          service.call

          expect(call).to have_been_requested.twice
          expect(user.reload.private_metadata['spl_access_token']).to eq('new')
        end
      end

      # The production message is Polish, so the text cannot tell the caller what happened.
      it 'marks the error as an expired session when it cannot be renewed' do
        answer(path, { 'errorCode' => 'NOT_AUTHORIZED', 'msg' => 'Nie uprawniony do tej operacji' })
        answer('oauth/token', { 'errorCode' => 'NOT_AUTHORIZED' })

        expect { service.call }.to raise_error(Spl::SessionExpired)
      end

      it 'does not mark other errors' do
        answer(path, { 'errorCode' => 'INTERNAL_ERROR', 'msg' => 'x' })

        expect { service.call }.to(raise_error { |error| expect(error).not_to be_a(Spl::SessionExpired) })
      end

      it 'renews first when the token is about to expire' do
        user.update!(private_metadata: user.private_metadata.merge('spl_token_expires_at' => 1.minute.from_now.to_i * 1000))
        answer('oauth/token', new_tokens)
        call = answer(path, { 'errorCode' => '0', 'response' => {} })
               .with(body: hash_including('context' => { 'prgCode' => 'PRG', 'oauthToken' => 'new' }))

        service.call

        expect(call).to have_been_requested.once
      end
    end
  end

  it 'confirms the card from the customer data SPL returned for their own token' do
    answer('cwp/customer/me', { 'errorCode' => '0', 'response' => { 'mainCard' => { 'no' => '5100000000001' } } })

    Spl::MeService.new(user, store).call

    expect(Spl::VerifiedCard.number(user.reload)).to eq('5100000000001')
  end
end
