# Final report: Restaurant Automation and Analytics System

## 1. What it is

A system that runs a restaurant's floor and then learns from it. A customer scans the QR code on a table, browses the menu on their own phone and orders, with no account. A waiter accepts or rejects the order, the kitchen cooks it, and the status shows live on the waiter's, the kitchen's and the customer's screens. Cooking takes ingredients off the shelf, the bill is computed and paid, and the admin gets sales and gross-profit analytics plus machine-learning insights.

The project is an academic final-year project that is also meant to be usable in a real restaurant. That shaped the rules it was built under: the schema is managed by migrations, money is exact, stock has a ledger, nothing is faked in production, and ML results are reported honestly.

| Part | Technology |
|---|---|
| Backend | FastAPI, SQLAlchemy 2, Alembic, PostgreSQL, JWT (argon2 password hashes) |
| App | Flutter: BLoC, GoRouter, Dio, fl_chart. The customer web app and the staff apps are one codebase |
| ML | pandas, scikit-learn (random forest, KMeans), mlxtend (Apriori), joblib |
| Live updates | WebSocket, with REST re-sync after every reconnect and a 30 s poll as fallback |

## 2. What was built

**People and access.** Four roles: customer (anonymous, tied to one table visit), waiter, kitchen, admin. Tokens are revoked immediately on deactivation or password change. Every permission is enforced on the backend. The app only hides what a role cannot use.

**Tables and QR.** Tables with waiter assignment, QR codes that open the customer app, QR regeneration, and dining sessions that group one visit's orders and bill. A table can have only one open visit (a database constraint).

**Menu and stock.**
- **Menu:** categories and dishes with photos, a vegetarian flag, and sold-out toggling by the kitchen.
- **Stock:** ingredients with unit conversion (kg/g, l/ml), recipes, suppliers and purchase orders. Stock enters only through purchases and adjustments.
- **Ledger:** every change is a ledger row, and the cached stock always equals the sum of its ledger rows and its batches. Cooking deducts stock first-expiring-first. If an ingredient is short, "Start cooking" is refused with a list of what is missing, and stock never goes negative.
- **Waste:** ingredient and dish waste, costed at the actual batch prices.

**Orders.** One state machine (pending → accepted → preparing → ready → served → completed, with rejected and cancelled branches) decides which role may make each move. Every change is written to a history table and pushed live. Prices come from the database, never from the client, and are snapshotted on the order.

**Billing.** Subtotal, then a discount (admin only), then a 10% service charge, then 13% VAT. Each step is rounded half-up to the paisa. Part payments are allowed, overpaying is not, and full payment completes the orders, closes the visit and sends the table to cleaning. Rates are editable and existing bills keep the rates they were made with.

**Analytics (admin).** Sales, orders, average order, gross profit and margin, best and worst sellers, vegetarian split, categories, dish profitability, ingredient use, and discount, refund and waste totals, all filterable by date, category and dish. Only completed (paid) orders count, grouped by the local Kathmandu day. Gross profit is sales minus the actual cost of the batches used. Net profit is deliberately not reported, because operating expenses are not recorded. Dishes without a recipe are flagged, since their profit would be overstated.

**Machine learning (admin presses Train; nothing retrains by itself).**
- **Dishes ordered together.** Apriori over completed orders gives rules with support, confidence and lift. They power "Goes well with" in the customer's cart and the waiter's order editor.
- **Sales forecast (7 days).** A random forest on lag, rolling and weekday features, compared on the last 28 days with the simple baseline "same weekday last week". The model is used only if it strictly beats the baseline. Otherwise the baseline is used, and the screen says so. The range shown is the 10th–90th percentile of the test errors.
- **Ingredient demand (7 days).** Per-dish demand is forecast, multiplied by recipe quantities and converted to base units, then compared with stock. The result is a shortage-first reorder list.
- **Visit groups.** KMeans over paid table visits (spend, portions, hour opened, vegetarian share, minutes at the table), with k chosen by silhouette score. The screen always shows how distinct the groups are and says they are groups of visits, not of people.

Every training attempt is recorded (success, failed, or insufficient data), with its metrics and whether it ran on real or demo data. A failed or short-of-data attempt never replaces a working model.

## 3. Results on demo data

The real system starts empty. To demonstrate the ML, a separate database holds 180 days of **synthetic** history: 7,794 paid visits and about Rs 7.55 million in sales. It was produced by driving the real code (orders through the state machine, cooking through the ledger, bills through billing), so it exercises the whole system. Its patterns (busy Fridays and Saturdays, growth, dishes ordered together) were planted. **These results show that the methods work. They are not findings about any real restaurant.**

| Model | Result on the demo database |
|---|---|
| Dishes ordered together | 180 rules, strongest lift 5.5. Planted pairs were recovered (for example Paneer ↔ Gulab Jamun, Samosa → Masala Tea) |
| Sales forecast | Mean absolute error Rs 4,230 against Rs 6,716 for the baseline (37% lower), on the 28 days held out |
| Ingredient demand | Error 2.47 portions per dish per day against 3.29 for the baseline (25% lower) |
| Visit groups | 2 groups, silhouette 0.386 ("moderate"): small, low-spend visits (67%) and large, high-spend, mostly dinner visits (33%). More groups scored lower |

The forecast tests also include the opposite case: on a perfectly periodic history the baseline wins, and the system says so.

## 4. How it was tested

| Suite | Result |
|---|---|
| Backend (pytest, real PostgreSQL, migrations applied) | 252 pass |
| Flutter widget and unit tests | 66 pass |
| Flutter live tests (the app's own client against a real server) | 13 pass |
| `flutter analyze` | no issues |
| `flutter build web` | builds |

Notable tests:
- **Access matrix.** Every route is called as an anonymous caller, a customer, a waiter, kitchen staff and an admin, against a policy written from the design. A route with no policy entry fails the build, so no endpoint can ship without a decision about who may use it. Every order move is tried by every role from the right status.
- **End-to-end evening.** QR scan to paid bill to analytics, with live WebSocket feeds, checking stock, bill maths, discount rules, and that analytics match the evening to the paisa. Rejected and cancelled orders leave no trace.
- **Ledger invariant.** Cached stock equals ledger sum equals batch contents, checked after cooking, waste, purchases and adjustments.
- **Analytics on a hand-built fixture,** including orders either side of Kathmandu midnight.
- **ML on hand-built data:** known support, confidence and lift values, known cluster structure, and the "insufficient data" and "model loses to baseline" paths.

## 5. Decisions worth knowing

- **One "Start cooking" button** for the kitchen, because that is the moment stock leaves the shelf.
- **Customers stay anonymous.** That is why segmentation groups visits and says so.
- **Honest ML:** a model must beat a naive baseline on a time-based hold-out before it is used. Accuracy is never invented, and demo data is a separate, labelled database that real data can never be mixed into (the seed script refuses any database not named `*_demo`).
- **A seven-day horizon** for forecasts, so every forecast day is predicted from real data and the hold-out measures exactly what is forecast.
- **Gross profit only.**
- **Live updates in one process.** The WebSocket hub is in memory, so the API must run with a single worker. This is stated in the Dockerfile and the setup guide.

## 6. Limitations

- **Docker was not run.** The Dockerfile and docker-compose.yml were written carefully but never executed, because Docker was not installed on the development machine. The local setup (see SETUP.md) is what was tested, including a clean export of the repository.
- **No real restaurant data.** Nothing here has run in a real restaurant. All ML figures come from synthetic data.
- **No scheduled retraining.** Models learn only when an admin presses Train.
- **Ingredient shortfall ignores open purchase orders,** so check Purchasing before ordering more. Forecasts exist only for dishes sold in the last 4 weeks.
- **Visit groups are visits, not people.** One person can appear in different groups on different days. A weak structure is flagged on screen.
- **Concurrency is not tested.** Two staff accepting the same order at once is handled with row locks, but the test client shares one database session and cannot prove it.
- **Single server.** One API process, one database. No horizontal scaling, no offline mode.
- **Not covered by tests:** WebSocket token expiry, and how the charts look in a real browser (they are tested as widgets and build, but were not inspected by eye).
- **Customer app** does not show the DEMO DATA strip (staff screens do).
- **Date presets** in the dashboard use the device's date, not the restaurant's.
- **Dashboard** does not update live.
- **Not built:** net profit and expenses, online payment, delivery, loyalty accounts, multi-branch.
- **Dependency note:** matplotlib is installed only because mlxtend requires it.

## 7. Possible next steps

Run it for a real trial period and replace demo results with real ones. Add scheduled retraining. Count open purchase orders in the shortfall. Add a concurrency test against a real server. Add expenses so net profit can be reported. Put it behind HTTPS on a real host.
