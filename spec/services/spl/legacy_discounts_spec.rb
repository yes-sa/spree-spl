# frozen_string_literal: true

require 'rails_helper'
require 'rake'

# Upgrade path for Spree 5 data: spree:migrate_adjustments_to_typed_rows makes
# manual Discount rows from SPL adjustments without their preferences;
# spl:tag_legacy_discounts puts the Sparta provenance back.
RSpec.describe Spl::LegacyDiscounts do
  let(:order) { create(:order_with_line_items, line_items_count: 2, state: 'complete') }
  let(:line_item) { order.line_items.first }
  let(:legacy) { described_class.legacy_model }

  def legacy_adjustment(adjustable, amount:, label:, preferences:)
    legacy.create!(
      order_id: order.id, adjustable_type: adjustable.class.name, adjustable_id: adjustable.id, source_type: nil,
      source_id: nil, amount: amount, label: label, eligible: true, state: 'closed', mandatory: false,
      included: false, preferences: preferences.to_yaml
    )
  end

  # What Spree's migration leaves behind for a source-less adjustment.
  def migrated_row(line_item, amount:, label:)
    Spree::Discount.create!(order_id: order.id, line_item: line_item, kind: 'manual', amount: amount, label: label)
  end

  let!(:spl_adjustment) do
    legacy_adjustment(line_item, amount: -12.5, label: 'Club -10%',
                                 preferences: { external_source_type: 'SPL', external_name: 'UH7. Club -10%',
                                                trade_agreement_number: 'UH7' })
  end
  let!(:spl_row) { migrated_row(line_item, amount: -12.5, label: 'Club -10%') }

  let!(:admin_adjustment) do
    legacy_adjustment(order.line_items.second, amount: -2, label: 'Goodwill', preferences: {})
  end
  let!(:admin_row) { migrated_row(order.line_items.second, amount: -2, label: 'Goodwill') }

  before do
    order.update_columns(discount_total: -12.5,
                         metadata: { 'typed_adjustments_frozen' => 'totals_do_not_reconcile',
                                     'typed_adjustments_frozen_at' => '2026-12-01T00:00:00Z', 'other' => 'kept' })
  end

  it 'tags the migrated row with the Sparta metadata' do
    stats = described_class.tag!

    expect(stats).to include(tagged: 1)
    expect(spl_row.reload.metadata.to_h).to eq(
      'external_source_type' => 'SPL', 'external_name' => 'UH7. Club -10%', 'trade_agreement_number' => 'UH7'
    )
    expect(Spl::Discounts.spl?(spl_row)).to be(true)
  end

  it 'leaves rows of other manual adjustments alone' do
    described_class.tag!

    expect(admin_row.reload.metadata.to_h).to eq({})
  end

  it 'lifts the recalculation freeze when the SPL rows explain the discount total' do
    expect(described_class.tag!).to include(unfrozen: 1)

    expect(order.reload.metadata.to_h).to eq('other' => 'kept')
  end

  it 'keeps the freeze when the totals still do not reconcile' do
    order.update_columns(discount_total: -30)

    expect(described_class.tag!).not_to have_key(:unfrozen)
    expect(order.reload.metadata['typed_adjustments_frozen']).to eq('totals_do_not_reconcile')
  end

  it 'is idempotent' do
    described_class.tag!

    expect(described_class.tag!).to include(unmatched: 1)
    expect(Spl::Discounts.for_owner(order).count).to eq(1)
  end

  it 'runs as rake spl:tag_legacy_discounts' do
    Rake::Task.define_task(:environment)
    load Spree::Spl::Engine.root.join('lib/tasks/spl_metafields.rake') unless Rake::Task.task_defined?('spl:tag_legacy_discounts')

    expect { Rake::Task['spl:tag_legacy_discounts'].execute }.to output(/tagged: 1/).to_stdout
  end
end
