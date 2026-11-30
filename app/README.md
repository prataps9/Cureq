# CureQ App (Flutter)

One Flutter codebase that runs the CureQ clinic **staff console** on **Android, iOS, web, Windows, macOS and Linux**.
It talks to the existing Node/Express backend in `../backend` (REST + Socket.IO) — no backend changes required.

## What it does

| Area | Who | Backend routes used |
|---|---|---|
| Sign in (email + password), server URL picker | all staff | `POST /auth/login`, `GET /auth/me`, `GET /clinics/:id` |
| **Dashboard** – today's stats, 7-day volume & wait charts, revenue, today's appointments, doctor performance | admin | `/analytics/*`, `/features/clinics/:id/revenue` |
| **Live queue** – call next / finish, recall, skip, no-show, nudge, drag-to-reorder, walk-in tokens, real-time updates | admin, doctor | `/queues/:branchId/*` + Socket.IO `queue:updated` |
| **Appointments** – by day, check-in, cancel, pre-registered waitlist → queue | admin, doctor | `/appointments/*`, `/features/.../waitlist` |
| **Patients** – search + visit history | admin, doctor | `/patients*` |
| **Billing** – list, create invoice, mark paid (cash/card/UPI/insurance), cancel | admin | `/billing/*` |
| **Bill templates, AI draft, PDF, WhatsApp** – per-doctor price lists, one-tap bill from a served patient, "describe the visit" bill drafting, PDF print/share, send on WhatsApp | admin (quick bill: doctors too) | `/billing/templates/*`, `/billing/:branch/ai-draft`, `/billing/:branch/from-token/:token`, `/billing/invoice/:id/send-whatsapp` |
| **Reminders** – appointment, follow-up and unpaid-bill WhatsApp reminders (tap-to-send or automatic) | admin | `/reminders/*` |
| **Pharmacy & Lab** – order pipeline with live refresh | admin | `/prescriptions/orders/*` |
| **Clinic** – plan, branches, doctors (add/remove with schedule), waiting seats, TV ticker, broadcast to waiting patients | admin | `/clinics/*`, `/notifications/*` |

The UI is adaptive: bottom navigation on phones, navigation rail on tablets, extended rail on desktop/web.
Patients are intentionally not supported here — they keep using the website.

## Run

```bash
cd app
flutter pub get
flutter run -d chrome          # web
flutter run -d linux           # or windows / macos
flutter run                    # connected Android / iOS device or emulator
```

Pick the backend on the sign-in screen (tap the server address) or at build time:

```bash
flutter run --dart-define=API_BASE_URL=https://api.your-clinic.com
```

Defaults: `http://localhost:5000` (Android emulator: `http://10.0.2.2:5000`).

## Build

```bash
flutter build web --release        # build/web
flutter build apk --release        # or: appbundle
flutter build ios --release        # needs macOS + Xcode
flutter build windows | macos | linux --release   # on the matching OS
```

## Tests

```bash
flutter analyze
flutter test                                   # models + sign-in widget flow (fake API)

# Optional: full integration test against a running backend
CUREQ_LIVE_URL=http://localhost:5000 \
CUREQ_LIVE_EMAIL=admin@clinic.com CUREQ_LIVE_PASSWORD=... \
flutter test test/live_backend_test.dart
```

## Layout

```
lib/
  core/       api client (Dio), session/context providers (Riverpod), Socket.IO service, models
  features/   auth, shell (adaptive nav), dashboard, queue, appointments, patients, billing, orders, clinic, settings
  widgets/    shared UI (async view, stat cards, forms)
  router.dart go_router with auth + role redirects
```

## Notes

- **Rate limit:** the backend allows 100 requests / 15 min per IP (`security.middleware.ts`). Many staff behind one clinic router share that budget; consider raising it for production.
- **Web/CORS:** the backend already allows any origin, so the web build works when served from a different host.
- **Android cleartext:** `usesCleartextTraffic` is enabled in the manifest so you can test against `http://` dev servers. Remove it for a production release that uses HTTPS only.
- Add a doctor through the app and it also creates a default Mon–Sat 09:00–17:00 schedule (a doctor only appears in a branch through a schedule row); adjust the days in the form.
