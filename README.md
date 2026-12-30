# Spree SPL (SpartaLoyalty)

**Spree-spl** is a plugin that provides a promotion switcher for Spree, enabling enhanced loyalty program functionality.

## Compatibility
### Versions <= 1.7.x
Are compatible with Spree ~> 4.x and Rails <= 7.2
### Versions 2.x
Are compatible with Spree ~> 5.0–5.3 (API v2) and Rails >= 7.0, < 8.3
### Versions 3.x
Are compatible with Spree ~> 5.4+ (API v3) and Rails >= 7.0, < 8.3

Spree 5.4 replaced the Storefront API v2 (`Spree::Api::V2::Storefront::*`) with API v3 (`Spree::Api::V3::Store::*`). Version 3.x adds v3-compatible controller decorators, serializers, and routes. The v3 decorators are loaded automatically when Spree 5.4+ is detected.
## Installation

Add spree-spl to your Gemfile and run bundle install:

```sh
gem 'spree-spl'
```

_______
_______
_______

To add JavaScript to your application, enter the following in the terminal:

```sh
bin/rails g spl:install
```


After installation, add the following line to `Spree::Adjustable::AdjustmentsUpdaterDecorator#persist_totals`:

```sh
apply_spl_adjustments(attributes, totals)
```

Add the following lines to `Spree::OrderUpdaterDecorator#update_adjustment_total`:

```sh
skip_recalculation = check_spl_adjustments
return if skip_recalculation
```
_______

## Club session

SPL access tokens live for 24 hours. The gem exchanges the refresh token shortly before the access token expires, and
after SPL answers `TOKEN_EXPIRED` or `NOT_AUTHORIZED`. When that fails, the service raises its usual error marked with
`Spl::SessionExpired`, so the shop can ask the customer to connect the account again:

```ruby
Spl::Coupons::GetCouponsService.new(user, store).call
rescue Spl::SessionExpired
```

### Signing in again without an SMS (getOTP)

When the refresh token is refused as well, the gem can sign the customer in again with `getOTP`. It is off by default.
SPL has to grant the privilege to the API user first (demo and production separately); then switch it on per store:

```ruby
store.update!(private_metadata: store.private_metadata.merge('spl_get_otp_enabled' => true))
```

`getOTP` opens a club account without the customer's part, so it runs only for a card the customer has confirmed with an
SMS code before. The first connection always needs the SMS.

### Card number

Set `verified_card_only` so that a profile update cannot change the club card on the account:

```ruby
Spree::Spl.configure { |config| config.verified_card_only = true }
```

_______

Additionally, Add the following lines to view spree/checkout/_line_item.html.erb

```sh
<% if spl_adjustment(line_item) %>
  <div class="flex justify-between">
  <span class="text-red-500">
    <%= spl_adjustment(line_item)&.label %>
  </span>
    <span class="text-red-500">
      <%= "#{spl_adjustment(line_item)&.amount} zł" %>
    </span>
  </div>
<% end %>
```



#### Add these methods to any other endpoints involved in processing an order in your repository.

## Testing
To run tests type in terminal:
```sh
bundle update
bundle exec rake test_app
bundle exec rspec
```

