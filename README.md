# Spree SPL (SpartaLoyalty)

**Spree-spl** is a plugin that provides a promotion switcher for Spree, enabling enhanced loyalty program functionality.

## Compatibility
### Versions <= 1.7.x
Are compatible with Spree ~> 4.x and Rails <= 7.2
### Versions 2.x
Are compatible with Spree ~> 5.0–5.3 (API v2) and Rails >= 7.0, < 8.3
### Versions 3.x
Are compatible with Spree ~> 5.4+ (API v3) and Rails >= 7.0, < 8.3
### Versions 4.x
Are compatible with Spree ~> 6.1 (Store API v3 / Admin API v3, headless) and Rails >= 7.2, < 8.3.
No Rails storefront or admin views: club features are Store API endpoints, SPL discounts are
`Spree::Discount` rows (kind `manual`, Sparta data in `metadata`). Design: `docs/SPREE6.md`;
host upgrade steps: `docs/SPREE6-HOST.md`.

## Installation (4.x)

```ruby
gem 'spree-spl', github: 'yes-sa/spree-spl', branch: 'spree-6'
```

```sh
bin/rails spree_spl:install:migrations db:migrate
bin/rails spl:ensure_definitions          # SPL custom field definitions for every store
```

Sparta connection settings live in `store.metadata` (`spl_url`, `spl_api_user`, `spl_api_token`,
`spl_partner_code`, `spl_place_code`, `spl_prg_code`, `spl_mode`, `spl_update_status_mode`,
`spl_refund_mode`, `spl_pos_key`, `spl_signature_seed`).

Nothing has to be patched in the host: the engine prepends its totals and promotion-adjuster
decorators, reprices carts in Store API responses, registers the `order.paid` / `order.canceled`
subscriber (`UpdateSpartaStateJob`), the `user_from_club` promotion rule and the `spl_discounts`
field of the cart and order serializers.

Configuration (`Spree::Spl.configure`): the 3.x flags are unchanged; new in 4.x:
`store_api_reprice` (`:force` / `:fingerprint` / `:off`), `store_api_reprice_guard`,
`count_spl_in_discount_total`, `discount_total_external_sources`, `suppress_promotion_scopes`,
`order_promotions_ignore_spl` (order-level promotions computed from the pre-SPL item total, as in 3.x;
default `true`). SPL discount rows are read-only in the Admin API (422 `spl_discount_not_editable`).

Upgrading data from 3.x: run Spree's `spree:migrate_adjustments_to_typed_rows`, then
`bin/rails spl:tag_legacy_discounts` (and `spl:backfill_metafields` for pre-metafield data).

## Testing
Needs PostgreSQL (dummy app database `spree6_spl_test`):
```sh
bundle install
bundle exec rake test_app
bundle exec rspec
```
`spec/contracts/sparta_wire_contract_spec.rb` pins the exact request bodies sent to Sparta.

