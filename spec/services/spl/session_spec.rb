# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Spl::Session, type: :service do
  subject(:session) { described_class.new(user, store) }

  let(:card) { '5100000000001' }
  let(:base) { 'https://api.example.test/api/oauth' }
  let(:recovery) { true }
  let(:store) do
    create(:store, default_country: create(:country), private_metadata: {
             'spl_url' => 'https://api.example.test', 'spl_prg_code' => 'PRG', 'spl_api_user' => 'api-user',
             'spl_api_token' => 'api-token', 'spl_signature_seed' => 'seed', 'spl_get_otp_enabled' => recovery
           })
  end
  let(:user) do
    create(:user, private_metadata: { 'spl_access_token' => 'old', 'spl_refresh_token' => 'old-refresh', 'other' => 1 })
  end
  let(:cache) { ActiveSupport::Cache::MemoryStore.new }
  let(:expires) { 24.hours.from_now.to_i * 1000 }

  before { allow(Rails).to receive(:cache).and_return(cache) }

  def answer(path, *bodies)
    stub_request(:post, "#{base}/#{path}").to_return(*bodies.map { |body| { status: 200, body: body.to_json } })
  end

  def tokens(name)
    { 'errorCode' => '0', 'response' => { 'accessToken' => name, 'refreshToken' => "#{name}-refresh",
                                          'expires' => expires } }
  end

  def refused(code = 'NOT_AUTHORIZED')
    { 'errorCode' => code, 'msg' => 'refused' }
  end

  def connect_card
    Spl::Metafields.set_card_number(user, card)
    Spl::VerifiedCard.remember(user, card)
  end

  describe '#renew' do
    it 'exchanges the refresh token and stores the new expiry' do
      answer('token', tokens('new'))

      expect(session.renew).to be(true)
      expect(user.reload.private_metadata).to include('spl_access_token' => 'new', 'spl_refresh_token' => 'new-refresh',
                                                      'spl_token_expires_at' => expires, 'other' => 1)
    end

    it 'takes over the tokens another request has just stored instead of spending them again' do
      user
      Spree.user_class.find(user.id).update!(private_metadata: { 'spl_access_token' => 'theirs' })
      request = answer('token', tokens('new'))

      expect(session.renew).to be(true)
      expect(user.private_metadata['spl_access_token']).to eq('theirs')
      expect(request).not_to have_been_requested
    end

    # with_lock refuses a record with unsaved changes; the cart had that very failure in VS-621.
    it 'works on a user with unsaved changes and leaves them alone' do
      answer('token', tokens('new'))
      user.first_name = 'Unsaved'

      expect(session.renew).to be(true)
      expect(user.first_name).to eq('Unsaved')
      expect(user.first_name_changed?).to be(true)
    end

    context 'when SPL refuses the refresh token' do
      it 'signs the customer in again with getOTP' do
        connect_card
        answer('token', refused, tokens('recovered'))
        answer('getOTP', { 'errorCode' => '0', 'response' => { 'authCode' => 'code' } })
        login = answer('login', { 'errorCode' => '0', 'response' => { 'oauthCode' => 'oauth' } })

        expect(session.renew).to be(true)
        expect(user.reload.private_metadata['spl_access_token']).to eq('recovered')
        expect(login.with(body: hash_including('login' => card, 'password' => 'code', 'method' => 'OTP')))
          .to have_been_requested
      end

      it 'never asks for a code when the card was not confirmed by SMS' do
        Spl::Metafields.set_card_number(user, card)
        answer('token', refused)
        get_otp = answer('getOTP', tokens('x'))

        expect(session.renew).to be(false)
        expect(get_otp).not_to have_been_requested
      end

      it 'never asks for a code when the card on the account is not the confirmed one' do
        connect_card
        Spl::Metafields.set_card_number(user, '5100000000002')
        answer('token', refused)
        get_otp = answer('getOTP', tokens('x'))

        expect(session.renew).to be(false)
        expect(get_otp).not_to have_been_requested
      end

      it 'keeps the stored tokens and waits before the next attempt when getOTP is refused too' do
        connect_card
        refresh = answer('token', refused)
        answer('getOTP', refused)

        expect(session.renew).to be(false)
        expect(described_class.new(user, store).renew).to be(false)
        expect(refresh).to have_been_requested.once
        expect(user.reload.private_metadata['spl_access_token']).to eq('old')
      end

      context 'with getOTP switched off for the store' do
        let(:recovery) { false }

        it 'does not call it' do
          connect_card
          answer('token', refused)
          get_otp = answer('getOTP', tokens('x'))

          expect(session.renew).to be(false)
          expect(get_otp).not_to have_been_requested
        end
      end
    end

    it 'lets a connection problem through and does not try getOTP on it' do
      connect_card
      stub_request(:post, "#{base}/token").to_timeout
      get_otp = answer('getOTP', tokens('x'))

      expect { session.renew }.to raise_error(Net::OpenTimeout)
      expect(get_otp).not_to have_been_requested
      expect(session.renew).to be(false)
    end
  end

  describe '#renew_if_expiring' do
    def expiring_at(time)
      user.update!(private_metadata: user.private_metadata.merge('spl_token_expires_at' => time.to_i * 1000))
    end

    it 'renews a token that is about to expire' do
      expiring_at(1.minute.from_now)
      answer('token', tokens('new'))

      session.renew_if_expiring

      expect(user.reload.private_metadata['spl_access_token']).to eq('new')
    end

    it 'leaves a valid token alone' do
      expiring_at(2.hours.from_now)
      request = answer('token', tokens('new'))

      session.renew_if_expiring

      expect(request).not_to have_been_requested
    end

    it 'leaves a token with no known expiry alone' do
      request = answer('token', tokens('new'))

      session.renew_if_expiring

      expect(request).not_to have_been_requested
    end

    it 'does not break the page when SPL is down, as the old token may still work' do
      expiring_at(1.minute.from_now)
      stub_request(:post, "#{base}/token").to_timeout

      expect { session.renew_if_expiring }.not_to raise_error
    end
  end
end
