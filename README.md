# Restaurant Automation and Analytics System

Customers scan a table QR code, browse the menu and order from their phone. The waiter accepts or rejects the order,
the kitchen cooks it, and everyone sees its status live. Stock is deducted as dishes are cooked, bills are
generated and paid, and the admin sees sales, gross profit and machine-learning insights (forecasts, dishes
ordered together, visit groups).

- **Backend:** FastAPI, PostgreSQL, SQLAlchemy and Alembic. ML with pandas, scikit-learn and mlxtend.
- **App:** Flutter (BLoC, GoRouter, Dio, fl_chart). One codebase for the customer web app and the staff apps.
- **Roles:** customer (anonymous, per table visit), waiter, kitchen, admin.

| | |
|---|---|
| [docs/SETUP.md](docs/SETUP.md) | Install, run, test, demo data, Docker |
| [docs/PLAN.md](docs/PLAN.md) | Design, decisions and phase-by-phase status |
| [docs/FINAL_REPORT.md](docs/FINAL_REPORT.md) | What was built, how it was tested, limits |

Money is in NPR, with 13% VAT and a 10% service charge (both editable by the admin). Reports use the
Asia/Kathmandu day. Only gross profit is reported, because operating expenses are not recorded.
