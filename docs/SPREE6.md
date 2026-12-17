# spree-spl na Spree 6.1 — notatka projektowa

Wersja gemu: **4.0.0** (gałąź `spree-6`, start od `release-3.2.0`).
Źródło prawdy: zainstalowane `spree_core-6.1.1` / `spree_api-6.1.1` oraz dokumentacja
(`developer/how-to/custom-promotion`, `core-concepts/discounts`, `customization/workflows`,
`customization/api`).

Reguła nadrzędna (decyzja właściciela D3): **zachowanie i kontrakt API Sparty bez zmian**.
Rabat SPL jest liczony przez Spartę, per pozycja koszyka (`pos` = id pozycji), z osobną
pozycją dla dostawy; Spree tylko zapisuje wynik.

## 1. Co się zmieniło w Spree 6 i co to znaczy dla SPL

| Spree 5.x (dziś) | Spree 6.1 | Skutek dla SPL |
|---|---|---|
| `Spree::Adjustment` (polimorficzne, `eligible`, `preferences` dodane przez gem) | Typowane wiersze `Spree::Discount` / `Fee` / `TaxLine`, `metadata` (jsonb) | Rabat SPL = wiersz `Spree::Discount` |
| `Order` od koszyka do zamówienia | `Spree::Cart` (koszyk/kasa) → kopia do `Spree::Order` przy `carts.complete` | Wiersze zapisujemy na koszyku; Spree kopiuje je 1:1 (z `metadata`) do zamówienia |
| `private_metadata` / `public_metadata` | jedno `metadata` (migracja scala oba) | tokeny, stan transakcji, konfiguracja sklepu czytane z `metadata` |
| Metafields (`Spree::Metafield*`) | Custom fields (`Spree::CustomField*`), definicje per sklep | `Spl::Metafields` przepisane na custom fields; klucze bez zmian |
| `Spree.user_class` (`Spree::User`) | `Spree.customer_class` (`Spree::Customer`) | wszędzie klient = `cart.customer` / `order.customer` |
| `OrderUpdater`, `Adjustable::AdjustmentsUpdater` | workflow `carts.recalculate_totals` + rejestr `Spree.adjusters` | łaty z README (persist_totals, update_adjustment_total) znikają |
| Rails storefront + admin (ERB, Deface, Turbo) | Next.js (Store API v3) + `spree_dashboard` (Admin API v3) | widoki → endpointy Store API; admin → endpoint Admin API + TODO wtyczki |
| `payment_state == 'paid'` / `state == 'canceled'` sprawdzane w `OrderUpdater` i kontrolerach | zdarzenia `order.paid`, `order.canceled` | `UpdateSpartaStateJob` wołany z subskrybenta zdarzeń |

## 2. Reprezentacja rabatu SPL (najważniejsza decyzja)

**Wybrane: wiersz `Spree::Discount` rodzaju `manual`, oznaczony w `metadata`, zapisywany
przez serwisy SPL (jak dziś adjustmenty), nie przez silnik promocji.**

```ruby
Spree::Discount(
  kind: 'manual',
  line_item: li  # albo fulfillment: f (linia dostawy Sparty)
  cart: cart     # przed złożeniem zamówienia; po złożeniu Spree kopiuje na order
  amount: -discount,          # <= 0 (CHECK w bazie)
  label: 'Dla Patryka',        # etykieta dla klienta (jak dotąd)
  metadata: {
    'external_source_type'   => 'SPL',        # dawne preferred_external_source_type
    'external_name'          => '123L.Dla Patryka',
    'trade_agreement_number' => '123L'
  }
)
```

Dlaczego tak:

* Dokumentacja Spree wprost wskazuje „loyalty pricing” jako przypadek, który nie jest promocją.
  Rodzaje `Discount` są dwa (`promotion`, `manual`); wiersze `promotion` należą do silnika
  promocji, który kasuje wszystko, czego sam nie zapisał (`Adjusters::Promotion#cleanup_stale_rows`
  usuwa tylko `kind: promotion`). Wiersze `manual` przeżywają każde przeliczenie — dokładnie
  jak dzisiejsze adjustmenty SPL, które istnieją do następnej odpowiedzi Sparty.
* Kopiowanie koszyk → zamówienie (`Carts::Complete#copy_typed_lines!`) przenosi wszystkie
  atrybuty wiersza, w tym `metadata`, więc zamówienie ma te same rabaty per pozycja co dziś
  (TETA dostaje `external_source_type`/`trade_agreement_number` jak dotąd).
* Wiele rabatów na jednej pozycji (tryb `multi_coupon_adjustments`) = wiele wierszy, każdy z
  własną etykietą i nazwą Sparty — 1:1 z dzisiejszymi adjustmentami.
* Własna migracja Spree (`spree:migrate_adjustments_to_typed_rows`) już dziś zamienia
  adjustmenty bez źródła (czyli SPL) na `Discount kind: manual`; dzięki temu historyczne i nowe
  rabaty SPL mają tę samą postać (gem dodaje tylko brakujące `metadata`, zob. §9).

### 2.1 Sumy (`discount_total`)

W 5.x rabat SPL wchodził do `promo_total` pozycji i zamówienia (gem nadpisywał
`AdjustmentsUpdater`, a host dodawał SPL do `cart_promo_total`). W 6.1 `discount_total` liczy
tylko wiersze `promotion`. Żeby zachować sumy:

* `Spl::RecalculateTotalsDecorator` (prepend do `Spree::Carts::RecalculateTotals`, a więc też
  do `Spree::Orders::RecalculateTotals`) dolicza wiersze SPL do `discount_total` pozycji,
  dostawy i koszyka/zamówienia. `adjustment_total` i `total` Spree już je zawiera (sumuje
  wszystkie wiersze `Discount`).
* Flaga `Spree::Spl.config.count_spl_in_discount_total` (domyślnie `true`).
* `Spree::Spl.config.discount_total_external_sources` (domyślnie `['SPL']`) — wartości
  `metadata['external_source_type']` wierszy `manual` doliczanych tak samo; host dopisuje swój
  kredyt darmowej dostawy (dziś jego adjuster dodawał go do `promo_total`).

### 2.2 Pierwszeństwo Klubu nad promocjami Spree

Dziś (`RemoveSpartaDiscountService.destroy_not_spl_adjustments`): gdy którakolwiek pozycja ma
rabat SPL, wszystkie inne adjustmenty **na pozycjach** są kasowane; promocje na poziomie
zamówienia i dostawy zostają. (`check_spl_adjustments` i `CartDecorator#order_spl?` z gemu nie
są nigdzie wołane — martwy kod, nie przenoszony.)

W 6.1: `Spl::PromotionAdjusterDecorator` (prepend do `Spree::Adjusters::Promotion`) zwraca
pustą listę akcji dla zakresów z `Spree::Spl.config.suppress_promotion_scopes`
(domyślnie `[:line_item]`), gdy koszyk ma choć jeden wiersz SPL na pozycji. Silnik promocji
sam usuwa wtedy swoje wiersze z pozycji (cleanup), a wraca do nich, gdy SPL zniknie — tak jak
dziś promocje wracały przy kolejnej aktywacji.

Zakres `:order`: w 6.1 promocja „na zamówienie” jest rozdzielana na pozycje; dziś był to jeden
adjustment na zamówieniu, który SPL zostawiał. Zostawiamy go także w 6.1 (zakres `:order` nie
jest tłumiony).

**Baza promocji zamówienia = `item_total` sprzed rabatu SPL (decyzja właściciela, parytet z
3.2.0).** Spree 6.1 liczy promocję zamówienia od `discountable_base` pozycji, czyli od kwoty
pozycji po wierszach `manual` (także SPL). W 3.2.0 `CreateAdjustment#compute_amount` liczył od
`item_total` (plus dostawa), bez odejmowania SPL. `Spl::PromotionAdjusterDecorator` na czas
`order_level_candidates` i `apply_order_level_discount` dodaje wiersze SPL z powrotem do bazy
pozycji (`discountable_base`). Dzięki temu:

* kwota promocji procentowej i kwotowej jest identyczna jak w 3.2.0 dla tego samego koszyka;
* górny limit („nie więcej niż wartość pozycji”) liczy się od kwoty pozycji przed SPL, jak dziś;
* podział na pozycje idzie proporcjonalnie do kwot pozycji przed SPL.

Przełącznik: `Spree::Spl.config.order_promotions_ignore_spl` (domyślnie `true`; `false` = baza
Spree 6 po SPL). Specy: `spec/models/spl/order_promotion_base_spec.rb` porównują kwoty z wzorem
5.x (`-min(item_total + ship_total, compute(order))`) dla koszyka z rabatami SPL oraz promocją
10% i 20 zł.

Przypadek brzegowy: gdy SPL + udział promocji zamówienia przekroczą kwotę pozycji, wartość
pozycji netto może zejść poniżej zera. Suma koszyka jest wtedy taka sama jak w 3.2.0 (5.x
dopuszczało to samo: adjustment zamówienia nie znał rabatów pozycji). Promocje na dostawę
(`apply_fulfillment_discounts`) zostają bez zmian.

### 2.3 Odrzucone alternatywy

| Alternatywa | Dlaczego nie |
|---|---|
| Własna akcja promocji (`Spree::PromotionAction`, `discount_scope :line_item`, `compute_amount` = kwota Sparty) | Jedna akcja = jeden wiersz na pozycję z jedną etykietą (`persist_discount` klucz `promotion_action_id`); przepada wiele kuponów na pozycji i ich nazwy. `select_applicable` wybiera zwycięzcę spośród promocji — SPL konkurowałby z promocjami zamiast je wyłączać. Wymaga rekordu `Spree::Promotion` w bazie, edytowalnego w panelu. Rabat liczyłby się co przeliczenie, a dane Sparty musiałyby leżeć w cache koszyka. |
| Własny `kind` (np. `loyalty`) w `Discount` | `KINDS` zamrożone, walidacja `inclusion`, enum w serializerach i typach SDK (`DiscountKind`); trzeba by łatać walidację i typy. Dokumentacja wprost ogranicza rodzaje do dwóch. |
| `Spree::Adjusters::Base` liczący rabat przy każdym przeliczeniu (wywołanie HTTP do Sparty) | Przeliczenie biegnie m.in. wewnątrz blokady w `carts.complete` i wielokrotnie na żądanie; wywołanie zewnętrzne w każdym przeliczeniu łamie zasadę „brak I/O w transakcji” i mnoży ruch do Sparty. Dzisiejszy model (zapytanie przy akcji klienta + zapis wyniku) zostaje. Adjuster nie jest potrzebny, bo wiersze `manual` nie są kasowane. |
| `Fee` z ujemną kwotą | CHECK `amount >= 0`. |
| Rabat na poziomie zamówienia | Łamie D3 (per pozycja) i payload TETA. |

## 3. Ilość > 1

Bez zmian względem dziś: koszyk Sparty to jedna linia na pozycję (`pos: line_item.id`,
`quantity`, `amountGross` = cena jednostkowa albo suma linii wg `basket_amount_gross`), rabat
zwrotny dotyczy całej pozycji. Model „jedna sztuka = jedna pozycja” (B9) jest po stronie hosta;
gem go nie wymaga ani nie łamie.

Uwaga: identyfikatory pozycji koszyka i zamówienia są w 6.1 różne (kopie). Sparta widzi id
pozycji koszyka (transakcja `pending` powstaje przed złożeniem zamówienia); rozliczenie
(`UpdateSpartaStateJob`) bierze koszyk z odpowiedzi `find` Sparty, więc nowe id nie mają
znaczenia — kontrakt bez zmian.

## 4. Koszyk → zamówienie

| Krok | Dziś | Spree 6.1 |
|---|---|---|
| Wycena (checkOnly=true) | before_action kasy, `GET` koszyka API v3, `RecalculateOrderService` po zmianach koszyka | Store API: każda odpowiedź z koszykiem (`render_cart`) przelicza SPL przed serializacją (§6) |
| Rejestracja transakcji (checkOnly=false) | before_action na `update` przy `state=confirm` | before_action `POST /api/v3/store/carts/:id/complete` (poza blokadą koszyka) |
| Kopia rabatów | (jeden rekord `Order`) | `Carts::Complete` kopiuje wiersze `Discount` z `metadata`, custom fields koszyka i `metadata` koszyka (`spl_tx_no` itd.) |
| Token transakcji | `order.token` / `spl_tx_no` | `cart.token` = `order.token` (kopiowany), `spl_tx_no` w `metadata` |
| Potwierdzenie 'D' | `payment_state == 'paid'` po `OrderUpdater#update`, akcjach kasy i capture w panelu | zdarzenie `order.paid` → `UpdateSpartaStateJob(token, 'D', number, store)` |
| Storno 'C' | `state == 'canceled'` (j.w.) | zdarzenie `order.canceled` → `UpdateSpartaStateJob(token, 'C', number, store)` |

Zamówienie złożone ma w 6.1 „zamrożone” wiersze (adjustery nie działają na `completed`), więc
nic nie zmieni rabatu SPL po złożeniu — tak jak dziś po `complete`.

## 5. Numer karty i stan Klubu

* Custom fields (dawne metafields), te same klucze:
  * `spl.card_number` (short_text) i `spl.card_active` (boolean) na **Order** (a więc i na
    **Cart** — koszyk używa definicji zamówienia i kopiuje wartości przy złożeniu) oraz na
    **Customer**;
  * `consent.accept_spl_terms` (boolean) na **Customer**.
  * `storefront_visible: true` (odpowiednik `display_on: both`), `storefront_writable: false`
    (zapis tylko przez endpointy SPL z walidacją Sparty).
  * Definicje są w 6.1 per sklep → `Spl::Metafields.ensure_definitions!(store)`, rake
    `spl:ensure_definitions`.
* Tokeny Sparty klienta: `customer.metadata['spl_access_token' | 'spl_refresh_token']`.
* Stan transakcji: `cart.metadata` (`spl_tx_no`, `spl_tx_attempt`, `spl_basket_fingerprint`,
  `spl_coupon_version`, `spl_manual_coupons`, `spl_last_sale_coupons`) — kopiowane do zamówienia.
* Konfiguracja Sparty: `store.metadata` (`spl_url`, `spl_api_user`, `spl_api_token`,
  `spl_partner_code`, `spl_place_code`, `spl_mode`, `spl_update_status_mode`, `spl_refund_mode`,
  `spl_prg_code`, `spl_pos_key`, `spl_signature_seed`) — migracja Spree przenosi
  `private_metadata` → `metadata` bez zmian kluczy. Przeniesienie sekretów do szyfrowanej
  integracji (`Spree::Integration`) — TODO (04-gemy 3.13), poza zakresem tego portu.

## 6. Przeliczanie (workflows) — kiedy pytamy Spartę

* `Spl::RecalculateOrderService` (bez zmian w logice: synchronizacja karty klienta na koszyk,
  czyszczenie cache kuponów, odcisk koszyka, ponowienie z nowym `spl_tx_no` przy limicie).
* Store API: `Spl::Api::CartRepricing` (prepend do `Spree::Api::V3::CartResolvable#render_cart`)
  — każda odpowiedź Store API zwracająca koszyk (GET, zmiany pozycji, adres, dostawa, kody)
  najpierw przelicza SPL:
  * tryb `config.store_api_reprice` = `:force` (domyślnie; jak dzisiejsza kasa i koszyk hosta,
    które zawsze wołają z `force: true`), `:fingerprint` (wołaj Spartę tylko przy zmianie koszyka)
    albo `:off`;
  * `config.store_api_reprice_guard` — opcjonalny `proc(cart, customer)`; `false` pomija wycenę,
    `:without_customer` wycenia bez kopiowania karty klienta na koszyk (dziś host wołał
    `RecalculateOrderService(user: nil)` po wygaśnięciu sesji Klubu); host przenosi tu
    `Verona::Spl::ClearOrderMembership` i warunek `verona_club?` (`docs/SPREE6-HOST.md` §3).
  * Błędy Sparty są logowane i raportowane (`config.error_reporter`), koszyk zwracany bez SPL —
    tak jak dziś w `PromotionSwitcherService` (usuwa rabaty SPL przy błędzie).
* Po zapisie wierszy serwisy wołają `recalculate_totals!` właściciela (koszyk albo zamówienie)
  zamiast dawnego `Spree::Dependencies.cart_recalculate_service`.
* Sprzedaż końcowa (`checkOnly: false`, `PromotionSwitcherService.new(cart, false)`) biegnie w
  `Spl::Api::CartCompletion` (`before_action` akcji Store API `POST /carts/:id/complete`), poza
  blokadą i transakcją workflow `Carts::Complete`. Workflow przelicza potem sumy w blokadzie
  (`recalculate_in_lock`), więc zamówienie dostaje sumę po sprzedaży końcowej. Store API nie
  przekazuje `expected_total`, więc zmiana rabatu nie blokuje zamówienia. Klient musi jednak
  zobaczyć nową sumę; zachowanie kasy Next.js opisuje `docs/SPREE6-HOST.md` §9.
* Nie używamy `carts.recalculate.after_recalculate`: biegnie w transakcjach (`add_item`,
  `upsert_items`), a wywołanie HTTP w transakcji jest zabronione wzorcem Spree 6.

### 6.1 TODO: złożenie zamówienia z pominięciem Store API `complete`

Spree 6.1.1 woła `carts_complete_workflow` także z `Spree::Payments::HandleWebhook#complete_owner`
(sesja płatności rozliczona webhookiem, zanim klient kliknie „Zamawiam”), z
`Spree::Orders::FinalizeStaleDraftsJob` (dokończenie przerwanego FINALIZE) i z `Spree::Order`
(ścieżka admin/B2B). `before_action` gemu działa tylko w akcji Store API `complete`.

* `FinalizeStaleDraftsJob`: bez ryzyka. Zamówienie robocze powstaje dopiero po `before_action`,
  więc sprzedaż końcowa już się odbyła.
* Webhook PayU w obecnym porcie `spree_payu` (R1): rejestracja w PayU idzie w `authorize` w trakcie
  `complete`, więc webhook trafia na złożone już zamówienie (`order.completed?`) i nie składa go
  ponownie. Bez ryzyka.
* **Ryzyko:** przepływ „sesja płatności rozliczona przed `complete`” (webhook składa koszyk sam).
  Sprzedaż końcowa nie poleci, transakcja w Sparcie zostanie `pending`, a `UpdateSpartaStateJob`
  'D' dostanie `ORDER_NOT_FOUND` (pomijany, jak dziś). Kasa Verony nie może używać tego przepływu
  (`docs/SPREE6-HOST.md` §9 pkt 5). Pełne pokrycie wymaga hooka `Carts::Complete`
  (`validate`/`before_finalize`). Ten jednak biegnie w blokadzie albo po płatności, a wywołanie
  HTTP do Sparty, które może zmienić sumę po pobraniu pieniędzy, łamie D3/D4. Do decyzji przy
  wdrażaniu kasy Next.js (04-gemy 3.4 i 3.10, 03-backend H4).

## 7. Kupony i kody

* Kupony Klubu (CWP `coupon/find|activate|deactivate`) — serwisy bez zmian; endpointy Store API.
* Ręczne kody rabatowe realizowane przez Spartę (`manual_discount_codes`, `coupons[]` w `/api/tx/sale`)
  — serwisy bez zmian; osobny endpoint SPL. Natywne kody Spree (`POST /carts/:id/discount_codes`)
  działają obok bez zmian (tak jak dziś: osobne akcje `apply_discount_code` i `coupon_code`
  Spree). Ewentualne łączenie w jedno pole to decyzja UI w Next.js.

## 8. Endpointy

### Store API (`/api/v3/store`, wymagany klucz publiczny, JWT klienta gdzie zaznaczono)

| Metoda i ścieżka | Odpowiednik dziś | Auth |
|---|---|---|
| `GET /customer/loyalty` | dane konta Klubu (karta, aktywność, zgoda, połączenie, `me`) | JWT |
| `PATCH /customer/loyalty` (`spl: {card_number, card_active, accept_terms}`) | `profile#update` / v3 `customers#update` z `spl` (walidacja karty w Sparcie) | JWT |
| `GET /customer/loyalty/coupons` | `user.spl_coupons` | JWT |
| `PATCH /customer/login_code` (`phone`, `accept_spl_terms`) | `profile#login_code` (SMS OTP logowania) | JWT |
| `PATCH /customer/registration_code` (`phone`, `accept_spl_terms`, opcjonalnie `email`) | `profile#registration_code` (OTP rejestracji) | JWT |
| `POST /customer/connect_loyalty_account` (`user: {spl_auth_code, card_number?}`) | `profile#connect_loyalty_account` | JWT |
| `POST /customer/register_loyalty_account` (`user: {spl_auth_code}`) | `profile#register_loyalty_account` (z autopołączeniem przy `PERSON_*_ALREADY_EXISTS`) | JWT |
| `GET /carts/:id/spl` | rabaty SPL koszyka, kody ręczne, wynik ostatniej sprzedaży | token koszyka / JWT |
| `PATCH /carts/:id/update_spl_card_activate` (`spl: {card_active}`) | v3 `carts#update_spl_card_activate` | j.w. |
| `GET /carts/:id/spl/coupons` | lista kuponów w kasie | j.w. + klient |
| `POST /carts/:id/spl/coupons/activate` / `deactivate` (`coupon_code`) | `checkout#activate_coupon` / `deactivate_coupon` | j.w. + klient |
| `POST /carts/:id/spl/discount_codes` (`discount_code`) | `checkout#apply_discount_code` | j.w. |
| `DELETE /carts/:id/spl/discount_codes(/:code)` | `checkout#remove_discount_code` | j.w. |

Pole `spl_discounts` (lista wierszy SPL: etykieta, kwota, `external_name`, `trade_agreement_number`,
`line_item_id`/`fulfillment_id`) dodane do serializerów koszyka, zamówienia (Store API) i
zamówienia w Admin API (`cart_serializer`, `order_serializer`, `admin_order_serializer`) przez
`Spree.api.extension_fields` (bez podmiany serializerów).

### Admin API (`/api/v3/admin`)

| `GET /orders/:order_id/spl` | podgląd: karta, rabaty SPL, kody, numer transakcji, wynik sprzedaży | klucz sekretny / admin |

### 8.1 Wiersze SPL tylko do odczytu w Admin API (decyzja właściciela)

Dziś panel nie pozwalał edytować ani usuwać adjustmentów SPL. W Spree 6 Admin API pozwala zmieniać
każdy wiersz `Discount manual`, więc gem blokuje to dla wierszy SPL (`Spl::DiscountGuard`,
`app/models/spl/discount_guard.rb`):

* `Spl::DiscountGuard::AdminRequest` (`around_action` w `Spree::Api::V3::Admin::BaseController` i
  `Spree::Api::V3::Admin::ResourceController`; to dwie niezależne gałęzie dziedziczenia) włącza
  strażnika na czas żądania Admin API.
* `Spl::DiscountGuard::ReadOnly` (`before_update`, `before_destroy` w `Spree::Discount`) rzuca
  `ReadOnlyError`, gdy strażnik jest włączony, a wiersz w bazie jest SPL
  (`kind = manual` i `metadata.external_source_type` z `discount_total_external_sources`).
  Kontroler zamienia to na 422 w kopercie błędu Spree 6: `error.code = "spl_discount_not_editable"`,
  `error.message` z `spl.discounts.errors.read_only` (en/pl/cs/sk). Transakcja żądania jest
  wycofywana, więc zamówienie zostaje bez zmian.
* `Spl::DiscountGuard::DiscountsEndpoint` (prepend do `Admin::Orders::DiscountsController`) odrzuca
  `PATCH`/`DELETE` wiersza SPL od razu, przed `order_change_apply_service`.

Objęte ścieżki (specy `spec/requests/admin/spl_discounts_read_only_spec.rb`):

| Ścieżka | Wynik |
|---|---|
| `PATCH /orders/:id/discounts/:discount_id` (SPL) | 422, wiersz bez zmian |
| `DELETE /orders/:id/discounts/:discount_id` (SPL) | 422, wiersz bez zmian |
| `DELETE /orders/:id/discounts/:id` (inny wiersz `manual`) | 204 — bez zmian względem Spree |
| `DELETE /orders/:id/items/:id` (pozycja z wierszem SPL) | 422, pozycja i wiersz zostają |
| `DELETE /orders/:id/items/:id` (pozycja bez SPL) | 204 |
| `PATCH /orders/:id/items/:id` (ilość) | 200; wiersz SPL bez zmian (Spree nie dotyka wierszy `manual` przy zmianie ilości) |
| `POST /orders/:id/order_changes` (`remove_discount` / `update_discount` na SPL, `confirm: true`) | 422 |
| `PATCH /orders/:id/cancel` | 200; wiersz SPL zostaje, Sparta dostaje 'C' jak dziś |
| `GET /orders/:id/discounts` | wiersze SPL widoczne |

Poza Admin API (serwisy gemu, joby, konsola, migracje danych) wiersze SPL zmienia się normalnie.
Ograniczenie: zapisy z pominięciem callbacków (`update_columns`, `delete_all`, SQL) nie są
blokowane. Admin API Spree 6.1.1 takich nie używa dla `Spree::Discount`; przy aktualizacji Spree
trzeba to sprawdzić ponownie.

Panel: **TODO** wtyczka `spree_dashboard` (TypeScript) pokazująca ten endpoint na karcie
zamówienia i pole reguły „Członek klubu” (reguła `user_from_club` pojawia się sama w edytorze
promocji przez `/api/v3/admin/promotion_rules/types`).

## 9. Dane historyczne

`spree:migrate_adjustments_to_typed_rows` (Spree) zamienia adjustmenty SPL na `Discount manual`,
ale gubi kolumnę `preferences` i oznacza zamówienia z SPL jako `typed_adjustments_frozen:
totals_do_not_reconcile` (porównuje `discount_total` tylko z wierszami `promotion`, a dziś
`promo_total` zawiera SPL). Gem dodaje `rake spl:tag_legacy_discounts`, który:
1. dla każdego adjustmentu z `preferences` `external_source_type: SPL` znajduje odpowiadający
   mu wiersz `Discount manual` (zamówienie, pozycja/dostawa, etykieta, kwota) i wpisuje `metadata`;
2. zdejmuje flagę `typed_adjustments_frozen=totals_do_not_reconcile`, jeżeli po doliczeniu SPL
   suma się zgadza.

`rake spl:backfill_metafields` (stare klucze `spl_no_card`/`spl_card_active`/`accept_yc_terms`)
czyta teraz `metadata` (Spree scalił do niej `public_metadata`) i obejmuje klientów, zamówienia
oraz koszyki.

## 10. Co zostaje bajt w bajt

`Spl::SendRequestService` (Net::HTTP, `Content-Type: application/json`, `body.to_json`),
`Spl::UrlCreatorService` (ścieżki), wszystkie ciała żądań (`ver`, kolejność kluczy, podpisy
SHA256), `UpdateSpartaStateJob` (find/sale/saleRefund, ignorowane `ORDER_NOT_FOUND`,
`REQUEST_ALREADY_PROCESSED`). Zmienia się tylko źródło danych (`metadata` zamiast
`private_metadata`, `customer` zamiast `user`, cena wariantu do `notPromoted` z
`variant.amount_in(waluta domyślnego sklepu)` zamiast usuniętego `Variant#price` — ta sama
wartość co w 5.x bez `enable_legacy_default_price`). `spec/contracts/sparta_wire_contract_spec.rb`
przypina dokładne ciała wszystkich żądań (WebMock, porównanie stringów JSON).

Tokeny klienta zapisywane są z kluczami-stringami: `metadata` klienta w Spree 6 to zwykły
`Hash` (w 5.x `private_metadata` czytane obojętnie na typ klucza), a token jest czytany
w tym samym żądaniu.
