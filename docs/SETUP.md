# Setup guide

Two ways to run the system: **locally** (how it was developed and tested) or with **Docker Compose**.

## What you need

| Tool           | Version used                                  |
| -------------- | --------------------------------------------- |
| Python         | 3.11                                          |
| PostgreSQL     | 16 (any recent version works)                 |
| Flutter        | 3.47 (Dart 3.13), with Chrome for the web app |
| Docker Desktop | only for the Docker route                     |

## 1. Run locally

### 1.1 Database

Create an empty database (for example `restaurant`) and a second one for the tests (`restaurant_test`). Tables are created by migrations, never by hand.

### 1.2 Backend

From `backend/`:

```bash
python -m venv venv
venv\Scripts\activate            # Windows;  source venv/bin/activate on macOS/Linux
pip install -r requirements.txt
copy .env.example .env           # cp on macOS/Linux, then edit .env
```

Edit `.env`: the database URLs, and a `SECRET_KEY` from
`python -c "import secrets; print(secrets.token_urlsafe(48))"`.
`.env` is git-ignored. Never commit it.

```bash
alembic upgrade head             # creates every table
python -m app.create_admin       # first admin account (asks for the password)
uvicorn app.main:app --port 8000
```

Check `http://localhost:8000/health`. Interactive API docs are at `/docs`.
Run **one** uvicorn worker: live updates are held in the process's memory.

### 1.3 Web app (staff and customers)

From `frontend/restaurant_app/`:

```bash
flutter pub get
flutter run -d chrome --web-port 5000 --dart-define=API_BASE_URL=http://localhost:8000
```

Sign in with the admin account. Then, as admin:

1. **Staff**: create waiter and kitchen accounts.
2. **Menu**: add categories and dishes. Under **Inventory**, add ingredients and give each dish a recipe.
3. **Inventory → Purchases**: receive stock (stock only enters through purchases and adjustments).
4. **Tables**: add tables. Each has a QR code (print it, or open the link). Customers need no account.
5. **Settings**: restaurant name, VAT (default 13%) and service charge (default 10%).

For phones on the same Wi-Fi, use the computer's LAN address instead of `localhost` in `API_BASE_URL` **and** set
`CUSTOMER_APP_URL` in `backend/.env` to the web app's address, because the QR codes point there. Add that address to
`CORS_ORIGINS`.

### 1.4 Tests

```bash
cd backend
pytest                           # 252 tests; uses TEST_DATABASE_URL, wipes it each run

cd ../frontend/restaurant_app
flutter test                     # widget tests; the 13 live tests are skipped without a server
```

Live tests run against a real server (use the test database, never your real one):

```bash
# in backend/, with DATABASE_URL pointing at the *_test database
uvicorn app.main:app --port 8765
# in frontend/restaurant_app/
flutter test test/live_api_test.dart --dart-define=LIVE_API_URL=http://localhost:8765/api/v1 \
  --dart-define=LIVE_EMAIL=<an admin in that database> --dart-define=LIVE_PASSWORD=<its password>
```

(`pytest` drops and rebuilds the test database, so create that admin again afterwards.)

## 2. Demo data for the ML screens

A new restaurant has no history, so the analytics and ML screens start empty. To see them working, seed a
**separate** demo database with 180 days of synthetic history:

```bash
cd backend
python -m scripts.seed_demo            # creates <your database name>_demo and fills it (takes a while)
python -m scripts.seed_demo --reset    # wipe and rebuild it
```

It refuses to touch any database whose name does not end in `_demo`. To use it, start the API with
`DATABASE_URL` pointing at the demo database. Every screen then shows a **DEMO DATA** strip. The staff accounts
in it have random passwords nobody knows. Create an admin in the demo database to sign in:

```bash
# PowerShell:  $env:DATABASE_URL = "<the demo URL>"
python -m app.create_admin
uvicorn app.main:app --port 8000
```

Open **Analytics → Insights** and press **Train** on each model. The demo history contains planted patterns
(busy Fridays and Saturdays, growth, dishes ordered together) so the models have something to find. What they
find there says the methods work. It says nothing about any real restaurant.

## 3. Run with Docker Compose

> The Docker files were written but **not run** while building the project, because Docker was not installed on the
> development machine. Expect to fix small things on first use.

1. Copy `.env.example` (in the repository root) to `.env` and fill it in.
2. Build the web app once, pointing at the address where devices reach the API:
   ```bash
   cd frontend/restaurant_app
   flutter build web --dart-define=API_BASE_URL=http://localhost:8000
   ```
3. From the repository root:
   ```bash
   docker compose up --build
   ```
   The API runs the migrations on start. Web app: `http://localhost:5000`. API: `http://localhost:8000`.
4. Create the first admin:
   ```bash
   docker compose exec api python -m app.create_admin
   ```

Data lives in Docker volumes (`pgdata`, `media`, `ml_artifacts`). `docker compose down` keeps them;
`docker compose down -v` deletes everything.

## 4. Before using it for real

- Use a long random `SECRET_KEY` and a strong database password. Keep both out of git.
- Serve the API and web app over HTTPS (a reverse proxy such as Caddy or nginx), and set `CORS_ORIGINS` and
  `CUSTOMER_APP_URL` to the public addresses. Passwords and tokens travel over this connection.
- Back up the database. Stock, bills and sales history are the restaurant's records.
- Do not run the real system against the demo database.
