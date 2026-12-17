# frozen_string_literal: true

# Spree 5.x: SPL adjustments kept their Sparta provenance in a serialized
# `preferences` column. Spree 6 leaves `spree_adjustments` in place as the
# read-only rollback source of the typed-rows migration, and the
# `spl:tag_legacy_discounts` task reads this column from it. Guarded so it is
# a no-op on databases that already have it (every Verona database).
class AddPreferencesToSpreeAdjustments < ActiveRecord::Migration[7.2]
  def up
    return unless table_exists?(:spree_adjustments)
    return if column_exists?(:spree_adjustments, :preferences)

    add_column :spree_adjustments, :preferences, :text
  end

  def down
    return unless table_exists?(:spree_adjustments)

    remove_column :spree_adjustments, :preferences if column_exists?(:spree_adjustments, :preferences)
  end
end
