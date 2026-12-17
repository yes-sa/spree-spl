# Verona na Spree 6.1 — co host musi zmienić dla spree-spl 4.0

Dotyczy aplikacji Verona (dziś `release-3.2.0` gemu na Spree 5.6). Projekt gemu:
`docs/SPREE6.md`. Wiersze spisu: `04-gemy.md` 3.1–3.16, `03-backend.md` A14, D3, G9, H4, I5,
I14, I17.

Zasada: logika SPL (rozmowa ze Spartą, zapis rabatów, sumy, rozliczenie 'D'/'C') jest w gemie.
Host przestaje łatać `Adjustment`/`OrderUpdater` i kontrolery Rails, a zostawia tylko
ustawienia, swoje reguły członkostwa i integracje (TETA, darmowa dostawa).

## 1. Gemfile i inicjalizatory (G9)

```ruby
gem 'spree-spl', github: 'yes-sa/spree-spl', branch: 'spree-6'   # wersja 4.0.0
```

`config/initializers/spree_spl.rb`:

* Flagi zostają bez zmian (D11): `multi_coupon_adjustments`, `basket_amount_gross :line_total`,
  `reprice_on_coupon_change`, `promotion_switcher_status_result`, `enhanced_discount_labels`,
  `manual_discount_codes`, `shipping_product_code 'UI00008-III00-000000-000'`,
  `shipping_amount_resolver`.
* Nowe opcje mają domyślne wartości zgodne z dzisiejszym zachowaniem Verony. Ustaw je tylko
  przy zmianie.

| Opcja | Domyślnie | Uwagi |
|---|---|---|
| `store_api_reprice` | `:force` | Jak dziś host: `RecalculateOrderService(force: true)` przy każdym widoku koszyka/kasy. Do rozważenia `:fingerprint`, żeby ograniczyć ruch do Sparty |
| `store_api_reprice_guard` | `nil` | Patrz §3 |
| `count_spl_in_discount_total` | `true` | SPL w `discount_total` jak dziś w `promo_total` |
| `discount_total_external_sources` | `['SPL']` | Dodaj `'VERONA_FREE_SHIPPING'` po przeniesieniu kredytu darmowej dostawy (§4) |
| `suppress_promotion_scopes` | `[:line_item]` | Pierwszeństwo Klubu nad promocjami na pozycjach |

* `config/initializers/spl.rb` (Sentry jako `error_reporter`) zostaje bez zmian.
* Usuń `config/initializers/verona_spl_profile_controller.rb`: `Spree::Account::ProfileController`
  nie istnieje w Spree 6.

## 2. Kod hosta do usunięcia (zastępuje go gem) — A14, I5

| Plik hosta | Co go zastępuje |
|---|---|
| `app/models/verona/spree/adjustable/adjustments_updater_decorator.rb` | `Spl::RecalculateTotalsDecorator` (SPL w `discount_total` pozycji, dostawy, koszyka/zamówienia) |
| `app/models/verona/spree/adjustable/adjuster/free_shipping.rb` | to samo + `discount_total_external_sources` (kredyt darmowej dostawy, §4) |
| wywołanie `perform_update_sparta_state_job` w `Verona::Spree::OrderUpdaterDecorator#update` | `Spl::OrderStateSubscriber` (`order.paid` → 'D', `order.canceled` → 'C') |
| `Verona::Spree::OrderDecorator#cart_promo_total` / `#cart_spl_adjustment_total` | `cart.discount_total` / `order.discount_total` (już zawiera SPL) |

`OrderUpdater` w Spree 6 nie istnieje, więc reszta tego dekoratora (`SendOrderJob.perform_async`)
musi się przenieść do subskrybenta zdarzeń hosta. To poza gemem (wiersz TETA/ERP).

## 3. Kontrolery Rails → Store API i Next.js (H4, I14, I17, 3.1–3.8, 3.11)

Do usunięcia, bo storefront Rails znika:

* `verona/spl/spree/storefront/profile_controller_*`;
* `checkout_controller_coupon_extension.rb`;
* `cart_auth_section_responder.rb`;
* `apply_spl_promotions_on_cart` w `line_items_controller_decorator.rb` / `orders_controller_decorator.rb`;
* `recalculate_current_order_for_spl!` w `user_sessions_controller.rb`;
* `spree/account/verona_club_controller.rb`;
* widoki `spl/*`, `_loyalty_coupons_list`, `_order_coupons_frame`, `*_coupon.turbo_stream.erb`.

Next.js woła endpointy gemu (pełna tabela: `docs/SPREE6.md` §8). Odpowiednik ekranu dziś:

| Dziś (Rails) | Spree 6 (Store API) |
|---|---|
| koszyk/kasa: lista rabatów SPL (`VeronaClubDiscountHelper`) | pole `spl_discounts` w każdej odpowiedzi koszyka i zamówienia (`label`, `amount`, `display_amount`, `external_name`, `trade_agreement_number`, `line_item_id` / `fulfillment_id`) |
| kupony w kasie (`load_user_coupons`, `activate_coupon`, `deactivate_coupon`) | `GET /carts/:id/spl/coupons`, `POST /carts/:id/spl/coupons/activate`, `POST /carts/:id/spl/coupons/deactivate` |
| VERONA10 (`apply_discount_code`, `remove_discount_code`) | `POST /carts/:id/spl/discount_codes`, `DELETE /carts/:id/spl/discount_codes/:code` (422: `spl_discount_code_<blank|invalid_format|not_valid>`) |
| przełącznik karty w kasie | `PATCH /carts/:id/update_spl_card_activate` |
| konto Klubu, OTP, rejestracja | `/customer/loyalty`, `/customer/login_code`, `/customer/registration_code`, `/customer/connect_loyalty_account`, `/customer/register_loyalty_account` (202 = „wpisz kod SMS”) |

Ponowna wycena przy każdym widoku koszyka dzieje się sama: gem przelicza SPL w `render_cart`
każdej odpowiedzi koszyka w Store API. Warunki z dzisiejszych dekoratorów hosta przechodzą do
`store_api_reprice_guard`:

```ruby
config.store_api_reprice_guard = lambda do |cart, customer|
  _coupons, expired = customer ? Spl::CustomerData.coupons_safely(customer, cart.store) : [nil, true]
  loyalty_customer = customer unless expired
  cleared = Verona::Spl::ClearOrderMembership.call(cart) unless loyalty_customer
  next false unless cleared || Spl::CustomerData.verona_club?(loyalty_customer)

  loyalty_customer ? true : :without_customer # dziś: RecalculateOrderService(user: nil)
end
```

Wylogowanie (dziś `user_sessions_controller.rb:47`) obsłuży ten sam guard. Następne pobranie
koszyka bez JWT czyści członkostwo.

## 4. Kod hosta do przepisania

### `Verona::Spl::ClearOrderMembership` (3.6)

* `private_metadata` → `metadata`.
* `order.updater.update` → `cart.recalculate_totals!`.
* Przyjmuje `Spree::Cart`; warunek `!order.completed?` zostaje.

### `Verona::Spl::ShippingAmountResolver` (3.9)

* `order.shipments` → `cart.fulfillments`.
* `shipment.adjustments.any? { … preferred_external_source_type != 'SPL' }` →
  ```ruby
  Spree::Discount.where(fulfillment_id: f.id).where('amount < 0').any? { |d| !Spl::Discounts.spl?(d) }
  ```
* `Verona::Checkout::SelectedShippingMethod` → odpowiednik hosta w 6.x (metoda dostawy wybrana
  na fulfillment).

### `Verona::FreeShipping` (A14 „darmowa dostawa”, I5)

* Kredyt to dziś adjustment z `preferred_external_source_type: 'VERONA_FREE_SHIPPING'`. W 6.x
  staje się `Spree::Discount` na dostawie:
  ```ruby
  Spree::Discount.create!(
    kind: 'manual', fulfillment: f, cart: cart, amount: -uncovered,
    label: CREDIT_LABEL, metadata: { 'external_source_type' => CREDIT_EXTERNAL_SOURCE }
  )
  ```
* Dodaj `'VERONA_FREE_SHIPPING'` do `discount_total_external_sources`.
* `Spree::Adjustable::AdjustmentsUpdater.update(shipment)` oraz `order.update_with_updater!` →
  `cart.recalculate_totals!`.
* Wiersze SPL na dostawie: `Spl::Discounts.for_fulfillment(f)`.
* `recalculate_spl!`: `user: order.user` → `user: cart.customer`.
* `hide_from_admin_adjustments?` przechodzi do wtyczki panelu (§7).

### `SendOrderJob` (TETA, 3.14, D9 — payload bajt w bajt)

* `item.adjustments.select { |a| a.preferred_external_source_type == 'SPL' }` →
  `Spl::Discounts.for_line_item(item).to_a`.
* `adjustment.preferred_trade_agreement_number` → `Spl::Discounts.trade_agreement_number(row)`.
  Bez zmian zostaje: suma kwot, referencja z najniższej kwoty, `'SPARTA_BEZ_UH'`, `source: 'loyalty'`.
* Promocje: `source_type == 'Spree::PromotionAction'` → `item.discounts.where(kind: 'promotion')`,
  a referencja to `row.promotion.metadata[:trade_agreement_number]`.
* `shipments_payload`: koszt dostawy minus wiersze `Spree::Discount` dostawy (SPL i kredyt), jak
  dziś `shipment.adjustments` bez podatku.
* **Promocje na zamówienie (D9).** W 5.x promocja „na zamówienie” była jednym adjustmentem
  zamówienia i nie trafiała do payloadu pozycji (`item_adjustments_payload` brał tylko adjustmenty
  pozycji). W 6.x Spree rozkłada ją na wiersze `Discount promotion` pozycji. Żeby payload był
  bajt w bajt, host musi pomijać w payloadzie pozycji wiersze promocji, których akcja jest
  zamówieniowa (`row.promotion_action` typu `CreateAdjustment`, a nie `CreateItemAdjustments`),
  Te same wiersze trzeba też pominąć w `item_amount` (`item.adjustment_total / quantity` → suma
  rabatów pozycji bez promocji zamówieniowych). W `order_adjustment_total` mają zostać, bo dziś
  `order.adjustment_total` zawierał adjustment zamówienia.

### Pozostałe miejsca

| Miejsce hosta | Zmiana |
|---|---|
| `Spree::User#verona_club?` | `Spl::CustomerData.verona_club?(customer)` |
| `Spree::User#spl_coupons` | `Spl::CustomerData.coupons(customer, store)`; te same klucze cache i czasy |
| `Spree::User#spl_data` | `Spl::CustomerData.me(customer, store)` |
| `SplUnauthorizedError` | `Spl::CustomerData::UnauthorizedError` |
| `spl_helper.rb` (`fetch_spl_coupons_safely`, `fetch_spl_data_safely`) | `Spl::CustomerData.coupons_safely`, `Spl::CustomerData.me_safely` |
| `order_customer_choices_decorator.rb` i prezenter CSV (3.14), odczyt `metafields` wprost | `Spl::Metafields.card_number(order)` / `Spl::Metafields.card_active?(order)` (custom fields) albo `order.custom_fields` |
| `_order_discount.html.erb` (`Spl::ManualCoupons.for_order`) | API bez zmian; w Next.js z `GET /carts/:id/spl` (`manual_discount_codes`) |

## 5. Dane — kolejność przy przejściu (3.16, D3)

1. Migracje upgrade Spree 5.6 → 6.x. Spree scala `public_metadata`/`private_metadata` w `metadata`,
   zamienia metafields na custom fields i tworzy `Spree::Customer`.
   Migracja gemu `AddPreferencesToSpreeAdjustments` to no-op, jeżeli kolumna już jest.
2. `bin/rails spl:ensure_definitions` tworzy definicje custom fields SPL w każdym sklepie.
3. `bin/rails spree:migrate_adjustments_to_typed_rows` (Spree) zamienia adjustmenty SPL na
   `Discount manual` i zostawia `spree_adjustments` na wypadek rollbacku.
4. `bin/rails spl:tag_legacy_discounts` dopisuje `metadata` Sparty do tych wierszy i zdejmuje
   flagę `typed_adjustments_frozen=totals_do_not_reconcile`, gdy SPL wyjaśnia różnicę sum.
   Sprawdź wynik: `unmatched` powinno być 0, a `unfrozen` ≈ liczba zamówień z SPL.
5. `bin/rails spl:backfill_metafields`, tylko jeżeli w `metadata` zostały stare klucze
   `spl_no_card`/`spl_card_active`/`accept_yc_terms`. Task jest idempotentny i obejmuje klientów,
   zamówienia i koszyki.

Koszyki otwarte w chwili przejścia dostaną rabaty SPL przy pierwszym pobraniu przez Store API
(`store_api_reprice :force`). Transakcje `pending` w Sparcie z koszyków sprzed przejścia rozlicza
`UpdateSpartaStateJob` po `token` (token koszyka = token zamówienia), bez zmian.

## 6. Konfiguracja sklepu (3.13)

Klucze w `store.metadata` (wcześniej `private_metadata`, migracja Spree przenosi je bez zmian):

| Grupa | Klucze |
|---|---|
| Połączenie i uwierzytelnienie | `spl_url`, `spl_api_user`, `spl_api_token`, `spl_signature_seed`, `spl_pos_key` |
| Partner i program | `spl_partner_code`, `spl_place_code`, `spl_prg_code` |
| Tryby | `spl_mode`, `spl_update_status_mode`, `spl_refund_mode` |

Dawny formularz w panelu (`add_private_metadata_to_store`) nie istnieje.

**TODO (3.13):** przenieść sekrety do `Spree::Integration` z szyfrowanymi preferencjami i dodać
formularz w panelu. Do tego czasu klucze ustawia się w konsoli albo przez Admin API sklepu
(`metadata`).

## 7. Panel (02-panel, 3.12)

* Reguła promocji „Członek klubu” (`user_from_club`) rejestruje się sama i pojawia w edytorze
  promocji.
* **TODO wtyczka `spree_dashboard`:** zakładka zamówienia czytająca
  `GET /api/v3/admin/orders/:id/spl`. Endpoint zwraca kartę, wiersze SPL, kody,
  `spl_tx_no`/`spl_tx_attempt` i wynik ostatniej sprzedaży. Wtyczka zastąpi też
  `spree/admin/orders/_promotions.html.erb` w części SPL. Admin API zamówienia ma już pole
  `spl_discounts`.
* Wiersze SPL są tylko do odczytu, jak dziś w panelu (decyzja właściciela). Gem odrzuca w Admin
  API każdą zmianę i usunięcie wiersza SPL: odpowiedź 422, koperta błędu Spree 6 z
  `error.code = "spl_discount_not_editable"`. Dotyczy to `PATCH/DELETE
  /orders/:id/discounts/:id`, `DELETE /orders/:id/items/:id` (pozycja z rabatem SPL),
  `POST /orders/:id/order_changes` (`remove_discount`/`update_discount`) i każdej innej akcji Admin
  API, która próbowałaby zmienić wiersz SPL przez model. Wtyczka panelu powinna ukrywać przy nich
  akcje „edytuj/usuń”, ale nie musi niczego blokować sama. Szczegóły: `docs/SPREE6.md` §8.1.

## 8. Decyzje właściciela (rozstrzygnięte)

1. **Promocja „na zamówienie” liczy się od `item_total` sprzed rabatu SPL**, jak w 3.2.0. Gem robi
   to sam (`order_promotions_ignore_spl = true`, domyślnie). Host nie musi nic zmieniać.
   Konsekwencja dla TETA: patrz §4 `SendOrderJob`, ostatni punkt.
2. **Wiersze SPL tylko do odczytu w Admin API** — §7.
3. **`expected_total` / finalna sprzedaż** — zostaje jak w projekcie. Co musi zrobić kasa Next.js,
   opisuje §9.
4. W trybie `:force` wycena SPL może iść wewnątrz blokady wiersza koszyka (`with_order_lock`)
   przy akcjach Store API. To świadomy kompromis (R-SPL): dziś wywołanie HTTP też szło w trakcie
   żądania.

## 9. Kasa Next.js — suma po finalnej sprzedaży Sparty (do wdrożenia przez zespół storefrontu)

Tło: gem rejestruje w Sparcie sprzedaż końcową (`checkOnly: false`) w `before_action` akcji
`POST /api/v3/store/carts/:id/complete`, tuż przed workflow `Carts::Complete`. Sparta zwykle
zwraca te same rabaty co przy ostatnim sprawdzeniu (`checkOnly: true` przy pobraniu koszyka).
Jeżeli jednak w międzyczasie zmieni się stan Klubu (kupon zużyty na innym kanale, wygasła karta,
zmiana umowy), wiersze SPL i suma koszyka zmienią się w chwili składania zamówienia. Dziś kasa
Rails po prostu renderowała stronę z nową sumą. Next.js musi zrobić to samo:

1. **Przed pokazaniem podsumowania i przed utworzeniem płatności / sesji płatności** wykonaj
   `GET /api/v3/store/carts/:id`. Gem przelicza w nim SPL (`checkOnly: true`). Pokazuj i
   przekazuj do płatności `total` z tej odpowiedzi, nie z pamięci podręcznej klienta.
2. **`POST /carts/:id/complete` bez `expected_total`** (tak woła je dziś Spree Store API; gem
   tego nie zmienia). Jeżeli w przyszłości SDK zacznie wysyłać `expected_total`, obsłuż błąd jak
   w punkcie 3.
3. **Obsługa błędu złożenia zamówienia.** Odpowiedź 422 ma kopertę
   `{ "error": { "code": "cart_cannot_complete", "message": …, "details": { "code": "cart_changed",
   "current_total": "…" } } }` (dryf sumy albo nieaktualne stawki dostawy) albo inny kod błędu
   płatności (np. `payment_returned`, brak pokrycia sumy). W każdym z tych przypadków:
   a) pobierz koszyk ponownie (`GET /carts/:id`);
   b) pokaż klientowi nową sumę i listę `spl_discounts` z komunikatem „Rabat Klubu się zmienił,
      sprawdź sumę” (tekst do ustalenia z biznesem);
   c) jeżeli płatność albo sesja płatności była już utworzona na starą kwotę, utwórz ją ponownie
      na nową sumę i dopiero wtedy pozwól ponowić „Zamawiam”.
4. **Sukces złożenia zamówienia.** Odpowiedź `complete` zwraca zamówienie. Stronę
   potwierdzenia, maile po stronie frontu i przekierowanie do PayU buduj z `total` i
   `spl_discounts` **z tej odpowiedzi**, nie z koszyka sprzed kliknięcia. Gdy `order.total` różni
   się od sumy pokazanej w kroku 1, pokaż nową sumę z tym samym komunikatem co w 3b. PayU
   rejestruje zamówienie w `Gateway::Payu#authorize` już na sumę po finalnej sprzedaży, więc
   klient zapłaci kwotę zgodną z zamówieniem.
5. **Zawsze przez `complete`.** Sprzedaż końcowa w Sparcie rejestruje się tylko w akcji Store API
   `complete`. Spree 6 umie też złożyć zamówienie z webhooka płatności
   (`Spree::Payments::HandleWebhook` → `carts_complete_workflow`) bez wywołania `complete`
   (przepływ „sesja płatności rozliczona przed kliknięciem”). Kasa Verony nie może używać tego
   przepływu dla koszyków z kartą Klubu. W przeciwnym razie transakcja w Sparcie zostanie
   `pending`, a `UpdateSpartaStateJob` ('D') jej nie znajdzie. Zgodnie z `spree_payu` (R1)
   rejestracja PayU idzie w `authorize` podczas `complete`, więc domyślny przepływ jest poprawny.
   Patrz TODO w `docs/SPREE6.md` §6.1.
