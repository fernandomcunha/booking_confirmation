# AGENTS.md

Rails 8.1 API on Ruby 4.0.9. No database: bookings live in memory and in a JSON file.

## Commands
- Run: `bin/rails s` (set `PORT` too if you use another port)
- Test: `bin/rails test`

## Layout
- `app/models`: data (`Booking`, `BookingStore`)
- `app/services`: actions (`DeliveryWorker`, `WebhookChannel`)
- `app/controllers`: `BookingsController` is the API, `FakeGuestController` is a demo device (development and test only)

## Rules
- Keep it simple. No extra layers, no code for needs we don't have.
- Keep code lines at 120 characters or less.
- Comments only for a non-obvious reason. Use plain words, short sentences.
- Every store call returns a future: wait with `.value!`.
- A `Booking` never changes. Make a new one with `.with(...)`.
- `DeliveryWorker` is the only sender. Do not send from a request.
- The webhook URL is server config (`GUEST_WEBHOOK_URL`), never request data.
- Add a test for every behaviour change, and run the full suite before finishing.
- If a design choice changes, update the DECISIONS table in `README.md`.

## Watch out
- The worker starts only under `bin/rails s`, not in the console or in tests.
- The saved file has a fixed format. Delete `tmp/bookings-development.json` if the format changes.
