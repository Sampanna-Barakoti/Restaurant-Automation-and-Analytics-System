# Restaurant Automation & Analytics System — Architecture and Development Plan

Status: **Phase 5 and Phase 6 complete** (demo database, market basket analysis, forecasting, segmentation, Insights screen). Phase 7 integration tests added. Phase 8 finalisation done (Docker files untested: Docker is not installed here).

---

## 1. Current repository state (inspected 2026-12-08)

| Area | Found | Notes |
|---|---|---|
| Git | 1 commit (`first commit`), only the Flutter scaffold is tracked | `backend/` is untracked |
| Root `.gitignore` | **Missing** | `backend/venv/` (and any future `.env`) would be committed by `git add .` |
| Backend | `backend/app/main.py`: FastAPI app with `/` and `/health` only | Keep it and extend it |
| `backend/requirements.txt` | Frozen pins: FastAPI 0.165, SQLAlchemy 2.1, Alembic 1.20, psycopg 3.3, pydantic-settings, python-dotenv | **Saved as UTF-16** (from PowerShell `pip freeze >`). Convert it to UTF-8 so git diffs and Docker work |
| `backend/venv` | Python 3.11.5; the packages above are installed | Missing: auth, testing and ML packages (section 9) |
| Flutter | `frontend/restaurant_app`: default counter app (Flutter 3.47.4, Dart 3.13.3) | `pubspec.yaml` has no project dependencies yet |
| Flutter `lib/` | Empty folders: `core/{api,constants,router,theme,utils}`, `features/{admin,analytics,auth,billing,customer,inventory,kitchen,menu,orders,recommendations,waiter}`, `shared/{models,widgets}` | The structure is good. It will be kept and filled in |
| `database/`, `docs/`, `ml/`, `tests/` | Empty | Proposed use in section 3 |
| PostgreSQL | psql 19.0, server accepting connections on :5432 | The project database has not been created yet |
| Databases | Main: `restaurant-automation`. Tests: `restaurant_test` (created and reset automatically by pytest) | Connection URLs are in the git-ignored `backend/.env` |
| Docker | **Not installed** | Needed only in Phase 8 (install Docker Desktop then) |
| Workflow figure | **Not attached to the request** | This plan follows the written workflow. Please share the figure if it differs |

---

## 2. System overview

```mermaid
flowchart LR
  subgraph Clients["Flutter (one codebase)"]
    C["Customer<br/>Flutter Web in phone browser<br/>(opened by table QR)"]
    W[Waiter app]
    K["Kitchen display<br/>(tablet / large screen)"]
    A["Admin / Manager<br/>(desktop / web)"]
  end
  subgraph API["FastAPI"]
    R[REST /api/v1]
    WS[WebSocket /ws]
    ML["ML module<br/>(pandas, sklearn, mlxtend)"]
  end
  DB[(PostgreSQL)]
  FS[(media/ images<br/>models/ artifacts)]
  C & W & K & A -- "HTTPS + JWT" --> R
  C & W & K & A -- "live status" --> WS
  R --> DB
  ML --> DB
  R --> FS
  ML --> FS
```

**Key decision: the customer side runs on Flutter Web.** Customers will not install an app to order at a table. The table QR contains a URL such as `https://<host>/#/t/<qr_token>`. The phone camera opens that URL in the browser, and the same Flutter codebase serves the customer screens. Staff use the same app on Android, tablet, desktop or web. `mobile_scanner` is still used for in-app scanning (for example, a waiter scanning a table QR to open that table).

---

## 3. Folder structure

```
restaurant-automation/
├─ .gitignore                 # NEW: venv, .env, media/, models/, __pycache__, etc.
├─ docs/                      # this plan, ERD, API docs, stock lifecycle, final report
├─ database/                  # ERD exports, backup/restore scripts (the schema itself comes ONLY from Alembic)
├─ ml/                        # notebooks and evaluation reports for the academic write-up
├─ tests/                     # Postman collection and end-to-end scripts
├─ backend/
│  ├─ .env.example            # committed; the real .env is git-ignored
│  ├─ alembic.ini, alembic/   # migrations
│  ├─ app/
│  │  ├─ main.py              # existing; routers and CORS get registered here
│  │  ├─ core/                # config.py, db.py, security.py, deps.py (auth/role guards), logging.py
│  │  ├─ realtime/            # WebSocket connection manager and event broadcasting
│  │  └─ modules/             # one folder per feature: models.py, schemas.py, service.py, router.py
│  │     ├─ auth/  users/  tables/  menu/  inventory/  suppliers/
│  │     ├─ orders/  billing/  waste/  analytics/  ml/
│  ├─ media/                  # uploaded food images (git-ignored)
│  ├─ ml_artifacts/           # trained model files (git-ignored)
│  └─ tests/                  # pytest: inventory deduction, cancellation, billing, authorization
└─ frontend/restaurant_app/lib/
   ├─ core/api/               # Dio client, auth interceptor, token refresh, WebSocket client
   ├─ core/router/            # GoRouter with role-based redirects
   ├─ core/theme/  core/constants/  core/utils/
   ├─ shared/models/  shared/widgets/   # buttons, cards, empty/error/loading states, form fields
   └─ features/<feature>/{data,bloc,view}/
        auth, customer, waiter, kitchen, admin, menu, orders, billing,
        inventory (+ suppliers, waste), analytics, recommendations, tables (new)
```

Backend modules do not use a separate repository layer: the SQLAlchemy session already does that job. Routers call service functions, and the service functions hold the business rules and transactions.

---

## 4. Order workflow and state machine

```mermaid
stateDiagram-v2
  [*] --> PENDING: customer places order (QR)
  [*] --> ACCEPTED: waiter places order for customer
  PENDING --> ACCEPTED: waiter accepts (all waiters notified, first accept wins)
  PENDING --> REJECTED: waiter rejects (with reason)
  ACCEPTED --> PREPARING: kitchen starts cooking  ⟵ STOCK DEDUCTED HERE
  PREPARING --> READY: kitchen marks ready
  READY --> SERVED: waiter hands over
  SERVED --> COMPLETED: bill paid and table session closed
  PENDING --> CANCELLED
  ACCEPTED --> CANCELLED: no stock effect
  PREPARING --> CANCELLED: manager only, consumed stock reclassified as waste
  READY --> CANCELLED: manager only, consumed stock reclassified as waste
```

| Status | Customer sees | Who can change it |
|---|---|---|
| PENDING | "Waiting for waiter confirmation" | Waiter: accept / reject / modify |
| ACCEPTED | "Sent to kitchen" | Kitchen: start. Waiter: modify or cancel |
| PREPARING | "Being cooked" | Kitchen: ready |
| READY | "Ready, coming to your table" | Waiter or kitchen: served |
| SERVED → COMPLETED | Bill available / paid | Waiter or admin after payment |

- Every transition is checked against this table on the **backend**, written to `order_status_history`, and pushed over WebSocket to the waiters, the kitchen, admin, and that table's customer session.
- A **dining session** groups all orders from one table visit. A table can have only one open session at a time (enforced with a partial unique index). The bill belongs to the session, so a table that orders twice gets one bill.
- **Proposed simplification:** the kitchen's "Accept order" and "Start preparation" become one action, **Start cooking**. Your written workflow goes straight from the kitchen seeing the order to cooking. Section 11 asks you to confirm this.

---

## 5. Stock deduction lifecycle

All stock is stored in each ingredient's **base unit** (g, ml or pcs). Other units are converted with a `units` table (kg→g ×1000, l→ml ×1000). Conversions between mass, volume and count are refused.

| Event | Stock effect | Ledger rows (`stock_movements`) |
|---|---|---|
| Order placed (PENDING / ACCEPTED) | **None.** An *availability check* refuses a cart whose recipes need more than is in stock (nothing is reserved; the binding check is at Start cooking). Dishes without a recipe are not stock-tracked | — |
| Order → PREPARING | **Deducted.** Recipe quantity × ordered quantity, taken from batches earliest-expiry-first (FEFO) at each batch's cost | `CONSUMPTION` (negative), one per batch used |
| Cancelled before PREPARING | None, because nothing was deducted | — |
| Cancelled after PREPARING | Food was cooked, so stock is **not** restored. The consumption is reclassified as waste | `REVERSAL` (+) and `WASTE` (−) per batch, plus a `waste_records` row (reason `cancelled_after_prep`) |
| Refund after payment | Money only (a refund row in `payments`); stock is unchanged | — |
| Purchase received | Creates a batch with its expiry date and unit cost | `PURCHASE` (+) |
| Ingredient wasted (expired, spoiled…) | Taken from the given batch, or FEFO | `WASTE` (−) |
| Food wasted (dropped, overcooked…) | Recipe expanded × quantity, FEFO | `WASTE` (−) per ingredient and batch |
| Stock count correction | Plus or minus, with a reason | `ADJUSTMENT` (±) |

**Consistency rules:**
- Each transition runs in one database transaction with `SELECT … FOR UPDATE` on the order and the batches it touches.
- **No double deduction:** `orders.stock_deducted_at` is set in the same transaction as the deduction. If it is already set, the deduction is skipped, so a repeated request or a double tap does nothing.
- `stock_batches.remaining_qty >= 0` and `order_items.quantity > 0` are CHECK constraints in the database.
- `ingredients.current_stock` is a cached total that only changes in the same transaction as a ledger row. A test checks that it always equals `SUM(stock_movements.quantity)`.
- If stock is still short when the kitchen presses Start cooking (for example, someone used it without recording it), the API returns **409** listing the missing ingredients. The manager records an adjustment or purchase, then the kitchen retries. Stock never goes negative. *(Alternative in section 11.)*
- Each movement stores the batch cost. Food cost and gross profit therefore use actual purchase prices, and later recipe changes do not alter past figures.

---

## 6. Database design (ER diagram)

```mermaid
erDiagram
  roles ||--o{ users : has
  users ||--o{ restaurant_tables : "assigned waiter"
  restaurant_tables ||--o{ dining_sessions : hosts
  dining_sessions ||--o{ orders : groups
  dining_sessions ||--o| bills : billed_by
  bills ||--o{ payments : receives
  orders ||--o{ order_items : contains
  orders ||--o{ order_status_history : logs
  menu_categories ||--o{ menu_items : groups
  menu_items ||--o{ order_items : ordered_as
  menu_items ||--o{ recipe_ingredients : "recipe line"
  ingredients ||--o{ recipe_ingredients : used_in
  units ||--o{ ingredients : base_unit
  suppliers ||--o{ purchase_orders : supplies
  purchase_orders ||--o{ purchase_order_items : contains
  purchase_order_items ||--o| stock_batches : creates
  ingredients ||--o{ stock_batches : stocked_as
  ingredients ||--o{ stock_movements : ledger
  stock_batches ||--o{ stock_movements : from_batch
  order_items ||--o{ stock_movements : consumed_by
  waste_records ||--o{ stock_movements : caused
  stock_adjustments ||--o{ stock_movements : caused
  ml_model_runs ||--o{ sales_forecasts : produces
  ml_model_runs ||--o{ ingredient_forecasts : produces
  ml_model_runs ||--o{ association_rules : produces

  users { int id PK; string email UK; string password_hash; int role_id FK; bool is_active; int token_version }
  restaurant_tables { int id PK; int number UK; int capacity; enum status; string qr_token UK; int assigned_waiter_id FK }
  dining_sessions { int id PK; int table_id FK; enum status; timestamptz opened_at; timestamptz closed_at }
  menu_items { int id PK; int category_id FK; string name; numeric price; bool is_vegetarian; bool is_available; bool is_active; string image_path }
  recipe_ingredients { int menu_item_id PK; int ingredient_id PK; numeric quantity; string unit_code FK }
  ingredients { int id PK; string name UK; string base_unit FK; numeric current_stock; numeric min_stock_level }
  units { string code PK; enum dimension; numeric factor_to_base }
  stock_batches { int id PK; int ingredient_id FK; numeric received_qty; numeric remaining_qty; numeric unit_cost; date expiry_date }
  stock_movements { bigint id PK; int ingredient_id FK; int batch_id FK; enum movement_type; numeric quantity; numeric unit_cost; int order_item_id FK; int waste_record_id FK; int adjustment_id FK; int created_by FK; timestamptz created_at }
  orders { int id PK; string order_number UK; int session_id FK; enum source; enum status; int accepted_by FK; timestamptz stock_deducted_at }
  order_items { int id PK; int order_id FK; int menu_item_id FK; int quantity; numeric unit_price; string special_instructions }
  bills { int id PK; int session_id FK; numeric subtotal; numeric discount; numeric service_charge; numeric tax; numeric total; enum status }
  payments { int id PK; int bill_id FK; enum kind; enum method; numeric amount; int received_by FK }
  waste_records { int id PK; enum waste_type; int ingredient_id FK; int menu_item_id FK; numeric quantity; enum reason; numeric cost }
  ml_model_runs { int id PK; string model_type; string version; enum data_source; jsonb metrics; jsonb params; string artifact_path; bool is_active }
```

Tables not drawn in full: `roles`, `menu_categories`, `suppliers`, `purchase_orders`, `purchase_order_items`, `stock_adjustments`, `order_status_history`, `sales_forecasts`, `ingredient_forecasts`, `association_rules`, and `restaurant_settings` (a single row holding the restaurant name, currency, VAT rate and service-charge rate, editable by admin).

**Changes from your entity list, with reasons:**
- **Recipes and Recipe Ingredients are one table.** A separate `recipes` table would be a 1:1 table with no data of its own. A recipe is the set of `recipe_ingredients` rows for a menu item.
- **Recommendation Records become `association_rules`** (antecedents, consequents, support, confidence, lift, model run).
- **Added `dining_sessions`** so that several orders from one visit share one bill. **Added `units`** for unit conversion. **Added `restaurant_settings`** for tax and service-charge rates.
- **Waiter assignment** is a column on the table (`assigned_waiter_id`). Assignment history was not requested.

**Conventions:**
- Money is `NUMERIC(12,2)` and quantities are `NUMERIC(14,3)`. Floats are never used.
- All timestamps are `timestamptz`.
- Items that have history are deactivated (soft delete) rather than hard-deleted, because past orders still refer to them.
- Order lines store `unit_price` at the time of ordering, so a later price change does not alter past bills.
- Indexes: `orders(status, created_at)`, `orders(session_id)`, `stock_movements(ingredient_id, created_at)`, `stock_movements(movement_type, created_at)`, `stock_batches(ingredient_id, expiry_date) WHERE remaining_qty > 0`, `order_items(menu_item_id)`, and a partial unique index on `dining_sessions(table_id) WHERE status='open'`.

---

## 7. API endpoint plan (`/api/v1`)

Role key: **C** customer session · **W** waiter · **K** kitchen · **A** admin · **P** public

| Module | Endpoints | Roles |
|---|---|---|
| Auth | `POST /auth/login`, `POST /auth/refresh`, `GET /auth/me` | P / any |
| Table session | `POST /public/tables/{qr_token}/session` → customer token scoped to that table visit; `GET /customer/session` | P / C |
| Users | `GET/POST /users`, `GET/PATCH /users/{id}` (deactivate by setting `is_active=false`; users are never hard-deleted) | A |
| Tables | `GET /tables?include_inactive=`, `POST /tables`, `PATCH /tables/{id}`, `POST /tables/{id}/regenerate-qr` (A); `PATCH /tables/{id}/status` (manual statuses only, no open visit), `POST /tables/{id}/sessions` (open visit, idempotent), `POST /tables/{id}/sessions/close` (only visits without orders) | W, A |
| Menu | `GET /menu/categories`, `GET /menu/items?q=&category_id=&veg=&available_only=` (`include_inactive=true` needs an admin token) | P |
| | `POST /menu/categories`, `PATCH /menu/categories/{id}`, `POST /menu/items`, `PATCH /menu/items/{id}`, `POST /menu/items/{id}/image` (JPEG/PNG/WebP checked by content, 2 MB max) | A |
| | `PATCH /menu/items/{id}/availability` (sold out / available) | K, A |
| Recipes | `GET /menu/items/{id}/recipe` (base-unit quantities, estimated cost and gross margin from the latest batch prices; null cost when any price is missing), `PUT /menu/items/{id}/recipe` (replaces the whole recipe, rejects mixed dimensions) | A (K read-only) |
| Ingredients | `GET /inventory/ingredients?include_inactive=&low_stock_only=` (A, K), `POST /inventory/ingredients`, `PATCH /inventory/ingredients/{id}` (base unit and stock are not editable) (A); `GET /units` (any staff) | A, K |
| Stock | `GET /inventory/batches?ingredient_id=&include_empty=` (K, A), `GET /inventory/alerts?expiring_within_days=3` (low stock + batches expiring or expired; K, A), `GET /inventory/movements?ingredient_id=&type=` (A), `POST /inventory/adjustments` (signed quantity in any compatible unit; found stock becomes a batch at the latest price, missing stock is taken FEFO) (A) | K, A |
| Suppliers | `GET/POST/PATCH /suppliers` (deactivate, never delete) | A |
| Purchases | `GET /purchase-orders?status=`, `POST /purchase-orders` (draft; units validated against each ingredient), `PATCH /purchase-orders/{id}` (draft → ordered, or cancelled; lines editable until received), `POST /purchase-orders/{id}/receive` (one batch per line, quantity and cost converted to the base unit) | A |
| Waste | `POST /waste` (ingredient: quantity in any compatible unit, optionally from one batch; dish: whole portions, recipe taken from stock; `cancelled_after_prep` is system-only), `GET /waste?from=&to=&type=&reason=`, `GET /waste/summary?from=&to=` (total, dish vs ingredient, by reason, top 10 items by cost) | K, A |
| Customer orders | `GET /customer/orders` (this visit only), `POST /customer/orders` (prices taken from the DB; at most 3 pending per visit → 429; sold out → 409), `POST /customer/orders/{id}/cancel` (own orders, only while PENDING) | C |
| Orders (staff) | `POST /orders` (waiter orders for a table: opens the visit if needed, starts ACCEPTED) | W, A |
| | `GET /orders?status=&table_id=` (default: all active, oldest first), `GET /orders/{id}` | W, K, A |
| | `POST /orders/{id}/accept`, `/reject` (reason required), `PUT /orders/{id}/items` (before cooking; kept dishes keep their price, change logged in history) | W, A |
| | `POST /orders/{id}/start` (FEFO stock deduction; 409 listing short ingredients), `/ready` | K, A |
| | `POST /orders/{id}/served` | W, K |
| | `POST /orders/{id}/cancel` (reason required; after cooking: A only) | W, A |
| Billing | `POST /sessions/{id}/bill` (create, or refresh until the first payment; 409 while any order is unserved), `GET /bills/{id}` (W, A), `GET /bills?from=&to=` (A), `GET /customer/bill` (C, own visit) | C, W, A |
| | `POST /bills/{id}/discount` (amount or percent, reason required, before any payment) | A |
| | `POST /bills/{id}/payments` (never more than due; full payment completes the orders, closes the visit, table → cleaning), `POST /bills/{id}/refund` (money only) | W, A (refund: A) |
| Settings | `GET /settings` (any staff), `PATCH /settings` (name, VAT %, service %; existing bills keep their rates) | A |
| Analytics | `GET /analytics/{summary, sales, items, categories, inventory, waste, profitability}?from=&to=&granularity=&category=&item=` | A |
| ML | `POST /ml/train/{sales_forecast,ingredient_forecast,basket,segmentation}`, `GET /ml/runs` | A |
| | `GET /ml/forecast/sales`, `GET /ml/forecast/ingredients`, `GET /ml/basket/rules` | A |
| | `GET /ml/recommendations?items=1,4` ("goes well with" in the cart) | C, W |
| Realtime | `WS /ws?token=…`: every staff role receives all order events; a customer visit token receives only that visit's orders. Bad, expired or revoked tokens are refused (close code 1008), and the server closes the socket when the token expires so the client reconnects with a fresh one | all |

WebSocket events: `order.created`, `order.updated` (since 4.7; payload = the order as returned by the REST API), `bill.updated` (4.8), `stock.low` (4.9, staff only, after a deduction or adjustment leaves an ingredient at or below its minimum); `table.updated` is not needed yet (table boards refresh on use). Clients re-sync over REST after every reconnect and keep a 30 s poll as a fallback.

Interactive API docs are generated automatically at `/docs`. A Postman collection will go in `tests/`.

---

## 8. Analytics and ML approach

- **Analytics** are SQL aggregations over orders, order items, stock movements and waste records, using **completed (paid) orders only**. An order belongs to the local day it was placed; days split at midnight in `RESTAURANT_TZ` (default `Asia/Kathmandu`). Revenue is line totals before discount, service charge and VAT; discounts, refunds and waste are reported as separate period totals. Endpoints (admin): `/analytics/summary`, `/trend?granularity=day|week|month`, `/items`, `/categories`, `/ingredients`, all with `from`, `to`, `category`, `item`.
- **Bill maths** (rounded half-up to the paisa at each step): base = subtotal − discount; service charge = base × service %; VAT = (base + service charge) × VAT %; total = base + service charge + VAT. Only served orders are billed. New orders are refused while a bill is part-paid.
- **Gross profit** = revenue − ingredient cost (the actual FEFO batch cost). **Net profit is not reported**, because operating expenses are not recorded.
- **Market basket analysis** uses mlxtend Apriori on completed orders, one basket per order. It returns support, confidence and lift. Below a minimum number of multi-item orders (default 100), the API returns `insufficient_data` instead of rules.
- **Sales forecasting** (7 days ahead) compares scikit-learn regression on lag, rolling and calendar features against a seasonal-naive baseline. All features are at least 7 days old, so every forecast day is predicted from real data and the hold-out test measures exactly what is forecast; a 14-day horizon would feed predictions back in as inputs and could not be tested honestly the same way. It uses a **time-based train/test split**, so no data is shuffled across time, and reports MAE and RMSE on the held-out recent period. A model must beat the baseline before it is shown as useful.
- **Ingredient demand forecasting** predicts per-item daily demand, then multiplies by recipe quantities and converts to base units.
- **Customer segmentation** uses KMeans with silhouette score. Customers are anonymous, so this clusters **dining sessions** (spend, item count, time of day, veg share), not people. This limitation will be stated in the UI and the report.
- **Model records:** every training run writes `ml_model_runs` with version, date range, sample count, metrics, parameters, `data_source` (`real`/`demo`) and the artifact path. Models are saved with joblib. Retraining is an admin button.
- **Demo mode:** `python -m scripts.seed_demo [--days 180] [--reset]` generates synthetic history into a **separate database** (`DEMO_DATABASE_URL`, default: the `DATABASE_URL` name plus `_demo`; any other name is refused), selected by `DATABASE_URL`. Orders, cooking, stock, bills and waste go through the real services; only timestamps are moved onto a simulated clock, with a fixed random seed. Demo staff get unknown random passwords; create an admin with `python -m app.create_admin`. `GET /api/v1/meta` reports `data_source`, and staff screens show a DEMO DATA strip. The production database never contains fake rows, and every result from the demo database is labelled **DEMO DATA** in the API and the UI.

---

## 9. Additional dependencies (need your approval)

| Package | Why | Alternative |
|---|---|---|
| `pyjwt` | Creating and checking JWTs | python-jose (unmaintained) |
| `pwdlib[argon2]` | Password hashing. FastAPI's docs now recommend it | passlib (unmaintained) |
| `python-multipart` | Image upload and the login form | Required by FastAPI for forms |
| `pandas`, `numpy`, `scikit-learn`, `mlxtend`, `matplotlib`, `joblib` | ML (already in your list; joblib comes with scikit-learn; matplotlib arrived as a mlxtend dependency and is not used yet) | — |
| `pytest`, `httpx` | Backend tests | — |
| Flutter: `flutter_bloc`, `equatable`, `go_router`, `dio`, `fl_chart`, `mobile_scanner`, `qr_flutter`, `flutter_secure_storage` | Your list (`equatable` makes BLoC state comparison simple) | — |
| Flutter: `web_socket_channel` | WebSocket client for live order status | — |
| Flutter: `intl` | Currency and date formatting | — |
| Flutter: `image_picker` | Choosing food images to upload | — |

**Deliberately not added:**
- **Redis / Celery.** WebSocket broadcasting works in-process, which is correct for a single server. If several servers are ever needed, PostgreSQL `LISTEN/NOTIFY` can be added without new infrastructure.
- **Cloud storage.** Images are stored in `backend/media/` and served by FastAPI.
- **Payment gateway.** Payments are *recorded* as cash, card or wallet (for example eSewa/Khalti). Online payment is not processed.

---

## 10. Roadmap

| Phase | Deliverable | Checked by |
|---|---|---|
| 2 | Root `.gitignore`, UTF-8 requirements, `.env.example`, config, database session, Alembic, **all models plus the initial migration**, seed roles, units and admin user, JWT login, role guards, CORS, logging | pytest: login, token refresh, role denial (401/403) |
| 3 | Flutter dependencies, theme, Dio with token interceptor, secure storage, GoRouter role redirects, login screen, role dashboards (shells), shared widgets | `flutter analyze`; widget tests for routing guards |
| 4.1–4.4 | Users, tables with QR, menu and categories with images, ingredients, units and recipes | API tests and screens |
| 4.5–4.7 | Customer QR ordering, waiter accept/reject and ordering for customers, kitchen display, **WebSocket live status** | Order state-machine tests (every allowed and every rejected transition) |
| 4.8 | Billing: subtotal, service charge, VAT, discount, payments, refund | Money calculation tests |
| 4.9–4.10 | Suppliers, purchases, batches, **stock deduction and reversal**, adjustments, waste, low-stock and expiry alerts | **Ledger tests:** deduction, double-tap, cancel before and after cooking, FEFO, ledger equals cached stock |
| 5 | Analytics endpoints and fl_chart dashboards with date, category and item filters | Calculation tests on known fixtures |
| 6 | Demo database seeder, Apriori, sales and ingredient forecasting, segmentation, recommendations API | Metrics recorded; insufficient-data paths tested |
| 7 | End-to-end integration, role-access matrix test, real-time test | Full scenario run |
| 8 | Cleanup, Dockerfile and docker-compose, setup guide, final report | Fresh-clone setup works |

Dependencies between modules: auth → users/tables → menu → ingredients/recipes → orders → kitchen/realtime → billing → inventory ledger → waste → analytics → ML. Inventory deduction depends on recipes and the order state machine, and analytics and ML need completed orders.

---

## 11. Decisions (approved 2026-12-08)

1. **Workflow:** section 4 matches the user's workflow figure. The approved plan is unchanged.
2. **Customers use Flutter Web** in the phone browser. No app install is needed.
3. **Customers stay anonymous**, with one session per table visit. Segmentation is therefore per visit, not per person.
4. **The kitchen has one button**, "Start cooking" (ACCEPTED → PREPARING).
5. **Short stock blocks Start cooking** with a 409 that lists the missing ingredients.
6. **NPR, 13% VAT, 10% service charge**, all editable by admin in `restaurant_settings`.
7. **The dependencies in section 9 are approved.**
8. **Only admins can give discounts.**

---

## 12. Feature checklist

- [x] Phase 1: repository inspection, architecture, ERD, API plan, roadmap
- [x] Phase 2: backend foundation
  - [x] root `.gitignore`, UTF-8 `requirements.txt`, `.env.example`, generated `.env`
  - [x] config, DB session, all 26 models, Alembic wired to the app settings
  - [x] argon2 password hashing, access and refresh JWTs, token revocation through `token_version`, role guards, CORS, logging
  - [x] `/auth/login`, `/auth/refresh`, `/auth/me`, admin `/users` CRUD, `python -m app.create_admin`
  - [x] pytest suite written (auth, RBAC, revocation, validation, schema constraints)
  - [x] initial migration `6992e58f9393` applied to `restaurant-automation`; seeds roles, units and settings (NPR, VAT 13%, service charge 10%)
  - [x] enum columns enforced by DB CHECK constraints (39 CHECKs in total); `alembic check` shows no drift; downgrade and upgrade round trip OK
  - [x] 21/21 tests pass
- [x] Phase 3: Flutter foundation
  - [x] packages: flutter_bloc, equatable, go_router, dio, flutter_secure_storage, intl (the remaining approved packages are added in the phase that uses them)
  - [x] `ApiConfig` (`--dart-define=API_BASE_URL`, Android-emulator default), Dio `ApiClient` with bearer token, queued single refresh-and-retry on 401, session-expired stream, `ApiException` with readable messages
  - [x] tokens in `flutter_secure_storage`; `AuthBloc` (restore session, login, logout, expiry)
  - [x] GoRouter role redirects (staff are kept inside their own area; the backend still enforces permissions)
  - [x] theme, responsive `RoleShell` (rail on wide screens, bottom bar on phones, user menu with sign-out), loading/empty/error widgets, login screen with validation
  - [x] Android: INTERNET permission for release; cleartext HTTP in debug only
  - [x] `flutter analyze` clean; 11 unit/widget tests; live API test (login, refresh, expiry) passes; `flutter build web` OK
- [x] Phase 4: core restaurant operations
  - [x] 4.1 user management: admin Staff screen (list, role filter, create, edit, reset password, deactivate; only changed fields are sent)
  - [x] 4.2 tables and QR codes: backend tables module (CRUD, waiter assignment, manual status rules, open and close visits, QR regeneration, public QR session endpoint, customer token scoped to one visit); Flutter table board (admin manages, waiter operates), QR dialog (`qr_flutter`), admin shell with Tables and Staff sections
  - [x] 4.3 menu and categories: backend CRUD, public filtered menu, image upload, kitchen/admin availability toggle; Flutter admin Menu section (filters, dish grid, category and dish dialogs, photo upload via `image_picker`), kitchen Menu availability screen, shared `Money` (exact paisa), `VegBadge`, `MenuImage`
  - [x] 4.4 ingredients, units and recipes: backend ingredient CRUD (fixed base unit, stock only through the ledger), low-stock flag, unit conversion service, recipe GET/PUT with cost and margin estimates; API decimals always fixed-format (`app/core/types.py`); Flutter admin Ingredients section and full-screen recipe editor (unit choices filtered by dimension, live cost and margin)
  - [x] 4.5 customer ordering: order state machine service (every transition audited in `order_status_history`), customer order endpoints; Flutter Web customer app at `/#/t/<qr_token>` (no login): menu with search, veg and category filters, cart with per-dish notes, confirmation dialog, My orders with progress steps and cancel-while-pending; status refreshes every 10 s until WebSockets arrive in 4.7
  - [x] 4.6 waiter order management: staff order endpoints (accept, reject, edit before cooking, cancel, served, order for a table) with row locks so two waiters can't both act; Flutter waiter area with Orders and Tables tabs, order board (needs confirmation / in progress), reason dialogs, order editor reusing the customer menu and cart; board refreshes every 10 s
  - [x] 4.7 kitchen display and WebSockets: kitchen start/ready endpoints, in-process WebSocket hub (`app/modules/realtime`) pushing order events to staff and to the table's customer; Flutter `LiveUpdates` client (reconnect with backoff, fresh token, re-sync), live waiter board with "new order" / "order ready" alerts, kitchen display (New → Cooking → Ready columns), live customer order tracking
  - [x] 4.8 billing: bill generation and refresh, admin-only discounts, split payments, admin-only refunds (money only), settlement closes the visit and completes the orders, `bill.updated` pushed live; Flutter bill screen (from the table sheet) with cash change calculator, admin Bills (by day) and Settings sections; the customer phone shows "thank you" after payment instead of reopening the table
  - [x] 4.9 inventory ledger: `app/modules/inventory/ledger.py` is the only code that moves stock; FEFO deduction at Start cooking (idempotent via `stock_deducted_at`, row locks, 409 on shortage), cancel-after-cooking reclassified as waste with a `waste_records` row, ordering-time availability check, suppliers, purchase orders (draft → ordered → received), adjustments, alerts, `stock.low` push; tests assert `current_stock == SUM(movements) == SUM(batch remaining)`; Flutter admin Inventory (Stock with alerts, ingredient batches and ledger, adjust stock; Purchases; Suppliers)
  - [x] 4.10 waste: waste recording through the ledger (FEFO or a chosen batch, costed at batch prices), dish waste expands the recipe, list and summary; Flutter Waste tab under Inventory (with cost summary), kitchen Waste section, one-tap write-off of expired batches
- [x] Phase 5: analytics
  - [x] 5.1 analytics API: summary (revenue, ingredient cost, gross profit, margin, veg/non-veg, discounts, refunds, waste), trend with empty periods filled, dish ranking with profit, categories, ingredient usage and waste; restaurant time zone for all date filters
  - [x] 5.2 Flutter Analytics section: date presets and custom range, category and dish filters, KPI cards, sales and gross-profit line chart (fl_chart), most and least ordered dishes, veg/non-veg split, category, profitability and ingredient tables; phone navigation moves sections past four under "More"
- [ ] Phase 6: market basket analysis · forecasting · ingredient demand · segmentation · recommendations
  - [x] 6.1 demo database seeder (180 days through the real order, ledger, billing and waste code), `/meta` data source, DEMO DATA strip
  - [x] 6.2 market basket analysis: Apriori (mlxtend) over completed orders, `ml_model_runs` record per run (success / insufficient_data / failed), rules in `association_rules`, admin `POST /ml/basket/train`, `GET /ml/basket`, `GET /ml/runs`; `GET /recommendations` (staff) and `GET /customer/recommendations` rank rules matching the cart; Flutter cart and waiter editor show "Goes well with" chips
  - [x] 6.3 forecasting: 7-day sales forecast and per-ingredient demand (dish demand x recipes, units converted), random forest vs a same-weekday-last-week baseline on a 28-day time-based hold-out, baseline used unless the model's MAE is strictly lower, range from test errors, joblib artifact, needs 84 days of history; admin `POST /ml/{sales,ingredient}-forecast/train`, `GET /ml/sales-forecast`, `GET /ml/ingredient-forecast` (reorder list: first day each ingredient runs short)
  - [x] 6.4 segmentation: KMeans over paid dining visits (spend, portions, hour opened, veg share, minutes at table), standardised, k = 2..6 by silhouette (scored on a 2,000-visit sample), groups named from their dominant time slot and how their averages compare with all visits, silhouette verdict (clear / moderate / weak) stored with the run, profiles in `ml_model_runs.metrics`, joblib artifact, needs 50 paid visits; admin `POST /ml/segmentation/train`, `GET /ml/segmentation`; pandas, scikit-learn and mlxtend are imported only when a model trains, so the API starts fast
  - [x] 6.5 Insights tab: Analytics now has Dashboard and Insights tabs. Insights shows, per model (sales forecast, ingredient demand, dishes ordered together, visit groups): the latest run with its DEMO DATA label, training time and sample count, the method and error against the baseline, a Train / Retrain button (5-minute timeout), and the results (forecast chart with likely range, shortage-first ingredient table that says open purchase orders are not counted, basket rules with plain-language definitions, visit groups with the weak-structure warning and "visits, not people" note). A failed or insufficient-data attempt is shown beside the results still in use. Client: `insights_api.dart`; tests: `insights_test.dart` plus a live test
- [x] Phase 7: integration and testing
  - [x] 7.1 role-access matrix (`backend/tests/test_access_matrix.py`): every route x anonymous / customer / waiter / kitchen / admin against a policy written from section 7, plus a check that no route lacks a policy entry; every order move (accept, reject, cancel, start, ready, served) tried by each role from the right status; out-of-order moves refused; customers cannot touch another table's orders
  - [x] 7.2 end-to-end evening (`backend/tests/test_end_to_end.py`): QR scan, order, accept, cook (FEFO stock deduction), serve, reject and cancel leaving no trace, bill maths, admin-only discount, split payment, visit closing, waste, analytics matching the evening to the paisa, ML models reporting insufficient data; live WebSocket feeds to the waiter and the customer throughout. The Flutter live tests (13) cover the same API from the app's own client
- [x] Phase 8: finalization
  - [x] secret scan: only `backend/.env.example` has ever been tracked, no credentials in tracked files
  - [x] fresh-clone check: a clean export of the repository, a new virtualenv from `requirements.txt`, 252/252 tests pass
  - [x] `backend/Dockerfile` (migrations on start, one worker, non-root), `backend/.dockerignore`, `docker-compose.yml` (PostgreSQL, API, nginx serving the Flutter web build), root `.env.example`. **Not run: Docker is not installed on the development machine**
  - [x] `README.md`, `docs/SETUP.md`, `docs/FINAL_REPORT.md`
  - [x] matplotlib stays: mlxtend requires it
