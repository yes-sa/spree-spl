# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Spl::VerifiedCard, type: :service do
  let(:user) { create(:user, private_metadata: { 'spl_access_token' => 'token' }) }

  it 'remembers the card and keeps the rest of the metadata' do
    described_class.remember(user, '5100000000001')

    expect(described_class.number(user.reload)).to eq('5100000000001')
    expect(user.private_metadata['spl_access_token']).to eq('token')
  end

  it 'does not keep the number as readable text' do
    described_class.remember(user, '5100000000001')

    expect(user.reload.private_metadata.keys).to include('spl_verified_card')
    expect(user.private_metadata['spl_verified_card']).not_to eq('5100000000001')
  end

  # Spree's Store API lets a signed-in customer write any `metadata`, which is this very column.
  it 'ignores a number the customer wrote there on their own' do
    user.update!(private_metadata: { 'spl_verified_card' => '5100000000002' })

    expect(described_class.number(user)).to be_nil
  end

  it "ignores a value copied from another customer's account" do
    other = create(:user)
    described_class.remember(other, '5100000000002')
    user.update!(private_metadata: { 'spl_verified_card' => other.reload.private_metadata['spl_verified_card'] })

    expect(described_class.number(user)).to be_nil
  end

  it 'has no number for an account that was never connected' do
    expect(described_class.number(create(:user))).to be_nil
  end
end
