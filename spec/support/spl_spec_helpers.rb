# frozen_string_literal: true

module SplSpecHelpers
  SPL_STORE_METADATA = {
    'spl_url' => 'https://spl.test',
    'spl_api_user' => 'user',
    'spl_api_token' => 'token',
    'spl_partner_code' => 'partner',
    'spl_place_code' => 'place',
    'spl_update_status_mode' => 'mode',
    'spl_prg_code' => 'PRG',
    'spl_mode' => 'mode',
    'spl_pos_key' => 'poskey'
  }.freeze

  # A Sparta (SPL) discount row as the services write it.
  def create_spl_discount(adjustable, amount: -1, label: 'SPL', external_name: 'promo', trade_agreement_number: 'UH1')
    Spl::Discounts.create(adjustable, amount: amount, label: label, external_name: external_name,
                                      trade_agreement_number: trade_agreement_number).tap do |discount|
      raise discount.errors.full_messages.to_sentence unless discount.persisted?
    end
  end

  # Runs the block with Spree::Spl.config values swapped, restoring them afterwards.
  def with_spl_config(**values)
    config = Spree::Spl.config
    previous = values.keys.index_with { |key| config.public_send(key) }
    values.each { |key, value| config.public_send("#{key}=", value) }
    yield
  ensure
    previous&.each { |key, value| config.public_send("#{key}=", value) }
  end
end
