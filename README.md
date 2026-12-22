# Booking Confirmation Delivery

A Rails API (no database) that creates a booking, gives it a 5-character confirmation code, and delivers the code to the guest by webhook. It keeps trying until the guest's device acknowledges it.

## HOW TO RUN

Ruby 4.0.9 and Rails 8.1.4.1 (no database needed).

```
bundle install
bin/rails s
curl -X POST localhost:3000/bookings -H 'Content-Type: application/json' \
  -d '{"reservationId":"R123","guest":"Ana","contact":{"type":"sms","value":"+5511999990000"}}'
```

The response does not contain the code. The code goes to the guest by webhook. In development a built-in fake guest (offline half of the time) receives it, so watch the `[guest]` and `[delivery]` lines in `log/development.log`. Then:

```
curl localhost:3000/<code>
```

Tests: `bin/rails test`

| Variable | Default | Use |
|---|---|---|
| `GUEST_WEBHOOK_URL` | the built-in fake guest | where confirmations are sent (required in production) |
| `FAKE_GUEST_OFFLINE_RATE` | `0.5` | how often the fake guest is offline |
| `BOOKINGS_FILE` | `tmp/bookings-<env>.json` | where bookings are saved |
| `PORT` | `3000` | set it too if you start the server on another port |

| Endpoint | What it does |
|---|---|
| `POST /bookings` | creates a booking. Body: `reservationId`, `guest`, `contact: {type: "sms" or "email", value}`. Returns `201 {reservationId, status}` |
| `PATCH /bookings/:reservationId/contact` | changes the guest's contact. Body: `contact: {type, value}`. Returns `204`, or `409` if the booking is already acknowledged |
| `GET /:code` | returns the booking and `delivery: {status, attempts, acknowledgedAt}`. The contact value is masked (`***0000`, `a***@example.com`) |
| `POST /bookings/:code/ack` | the guest's device confirms it received the code. Returns `204` |

### How it works

1. `POST /bookings` saves the booking with a random code (`a-z`, `0-9`) and answers.
2. `DeliveryWorker` runs on one background thread. Every second it takes the bookings that are not acknowledged and are due, and sends `{confirmationCode, reservationId, channel, to}` to the guest's webhook (`WebhookChannel`). `channel` is `sms` or `email`, and `to` is the guest's current contact.
3. If the guest does not answer, it waits longer each time: 1s, 2s, 4s... up to 60s. It never gives up. After 10 attempts it writes a warning to the log.
4. If the guest changes contact before the ack, the booking goes back to "due now" with the new contact and a fresh backoff. The old contact gets nothing more.
5. The guest's device calls `POST /bookings/:code/ack`. The booking then stops being sent.

Code layout:
- `app/models/booking.rb`: one booking (it cannot change after it is created).
- `app/models/booking_store.rb`: keeps bookings in memory and saves them to a JSON file.
- `app/services/delivery_worker.rb`: the loop that sends and retries.
- `app/services/webhook_channel.rb`: sends one confirmation over HTTP.
- `app/controllers/`: `BookingsController` is the API. `FakeGuestController` is a demo device (development and test only).

## ASSUMPTIONS

- **Channel:** a webhook over HTTP, sent to one URL from server config. The guest "subscribes" by that URL being configured. A real system would store one URL per guest. A client cannot send the URL in the request, because then it could make the server call any address.
- **Guest contact:** `contact` says how to reach the guest (`sms` or `email`) and can change until the ack. Both channels use the same webhook for now. The body says which one it is, and a real system would route it to an SMS or email provider. `guest` is only a name.
- **A contact change during a send:** the code may already be on its way to the old contact, and nothing can call it back. The worker reads the booking again right before it sends, so the window is very small. Once the old send ends, its result is dropped and the new contact is sent within a second.
- **Ids are text.** `reservationId` and `guest` are saved as text, so a number like `123` and the text `"123"` are the same booking, and `PATCH /bookings/123/contact` finds it.
- **Contact changes go through `PATCH` only.** A repeated `POST` with the same `reservationId` returns the existing booking (`200`) and ignores the `contact` in its body, so a client that wants a new contact must use `PATCH`.
- **Contact details are private.** `GET` and the logs show them masked, and the request log filters the `contact` and `to` fields.
- **An ack ends the delivery,** even if it came from the old contact. That guest already has the code.
- **Async read/write:** every store call returns a future (an async interface), so storage can become slow or remote later. `POST` answers after the booking is saved, so "OK" always means "saved". If "async" meant answering before the save finishes, the store would save in the background. I did not choose that, because a crash could lose a booking the client was already told about.
- **The guest can receive a message more than once, but sees it once.** A network cannot promise "exactly once": if an ack is lost, the server cannot tell it from a lost message. So the server may send again, and the device ignores a code it already has.
- **"Keep trying until acknowledged" means never give up.** The wait grows to a ceiling of 60 seconds, so a guest who comes back after an hour gets the message within a minute. The warning after 10 attempts only logs.
- **The ack is its own HTTP call** from the device to the server, after it received the message.
- **The same `reservationId` always returns the same booking,** so a client retry never creates a second code.
- **Codes use `a-z` and `0-9`** (36^5, about 60 million), and `GET /:code` is not case sensitive.
- **One process.** One lock (Mutex) protects the bookings, so two requests can never get the same code. The file is written to a new file and then renamed over the old one, so it is never half-written. If a save fails, the change in memory is undone.
- **One delivery loop is the only sender,** so a booking cannot be sent by two senders at once. One bad booking is logged and backs off like any failed attempt, and never blocks the others.
- **The fake guest exists only in development and test.**

## NOT BUILT

- **Several servers.** They would each have their own memory and overwrite each other's file. They would need a shared store and a way to claim a booking.
- **Storage:**
  - The whole file is rewritten on every change, including every delivery attempt.
  - `create` and `due` look at all bookings each time.
  - Bookings are never removed, so memory and the file grow forever.
  - A corrupt or old-format file stops the app at start.
  - The file is not flushed to disk (`fsync`), so a power cut right after a save can lose it. A process crash is safe.
- **Real async:** callers wait for each future with `.value!`, so today the async interface is a contract and not real concurrency.
- **Security:** no authentication. Anyone can read a booking or ack a code, and the 36^5 codes could be tried one by one. Webhook messages are not signed.
- **Who can change a contact:** `PATCH /bookings/:reservationId/contact` has no authentication, and every change sends to the new contact right away. Anyone who knows a `reservationId` could make the server send messages to any number or address. A real system needs proof that the caller is the guest (a token, or the old contact), and a limit on changes per booking.
- **Input checks:** `guest` is not validated, and neither is the format of an email address or phone number.
- **Delivery:** it sends one booking at a time, so many unreachable guests slow the loop. The worker starts only under `bin/rails s`.
- **Attempt history and metrics:** A booking only keeps its attempt count. There is no record of when each attempt happened or why it failed, and nothing shows how many bookings are waiting. Logs are plain text.
- **Real SMS and email providers** (both go through the same webhook today), **push**, **a UI**, and **a dashboard**. The warning in the log is the hook for one.

## AI LOG

I used Claude Code (model: Claude Sonnet 5.5) from planning to the final review.

- **Planning:** I gave it the brief and told it to use Rails and to keep everything simple, with no over-engineering. It proposed the design, and I questioned it.
- **Code and tests:** the AI wrote the first version of the code and tests. I then reviewed every file one by one, and nothing stayed until I approved it.
- **Review:** a code review ran two reviewers in parallel, one for code quality and one for the requirements. I used their findings to choose what to fix and what to write in NOT BUILT.

What I decided or corrected:
- The first design had the guest as an object inside the app.
  I said a webhook should be a real HTTP call, so the guest is now a separate HTTP receiver.
- It proposed a maximum number of attempts. I pointed out that this breaks "keep trying until acknowledged". Retries now never stop, and a log warning replaces the cap.
- The first version took the webhook URL from the request. The review showed this lets a client make the server call any address, so it is now server config.
- The review found that one bad booking could block all the others. That is fixed and tested.
- I chose an immutable `Booking` type, the `models` and `services` folders, and the route layout.

The AI also made mistakes during the work, such as a test with wrong timing and a smoke test that talked to an old server still running on the same port. Both were found and fixed before submission. I own all the code and can explain it.

## TIME SPENT

3h 20min

## DECISIONS

### `config/routes.rb`
| Decision | Reason |
|---|---|
| `GET /:code` at the root, kept last | the lookup URL is just the code, and it is the broadest route |
| One shared rule: the code is exactly 5 letters or digits | `GET /:code` and the ack route use the same rule, so `/up` or `/bookings` never match as a code |
| `ack` is a member route of `bookings` | it reads as "ack this booking" and it is a POST because it changes state |
| Fake guest route only in development and test | the demo device is never exposed in production |

### `app/controllers/bookings_controller.rb`
| Decision | Reason |
|---|---|
| `POST` does not return the code | the code must reach the guest out-of-band, through the webhook |
| `201` for a new booking, `200` for a repeated `reservationId` | the client can tell the two cases apart |
| `422` when `reservationId`, `guest` or a valid `contact` is missing | clear error for a bad request |
| `reservationId` and `guest` go through `to_s` | a number id and the same id as text must be one booking, and `PATCH` looks it up by text |
| `PATCH /bookings/:reservationId/contact`, not `:code` | the client that made the booking knows the `reservationId`. It never gets the code, and a guest who wants a new contact has probably not received it |
| The route accepts any `reservationId` without a `/` (dots, spaces, `@`, accents) | by default Rails reads `R.1` as id `R` with format `1`. A `/` must be sent as `%2F` |
| `contact` is read with strong parameters, and must be a hash | a string or a list gets a `422`, never a `500` |
| `GET` shows the contact masked, and the logs do too | the code is the only key to a booking, so it must not give out a phone number or an email |
| `409` when the booking is already acknowledged | the guest already has the code, so a new contact would get nothing |
| A new `contact` calls `worker.wake` | the new contact is sent within a second, and does not wait for its turn in the 1-second loop |
| `worker.wake` after creating | the first delivery starts at once and does not wait for the next 1-second round |
| Ack returns `204` or `404` | an ack can be sent twice without any harm |
| Store errors are not rescued | a failed save shows as a 500, never as a false "OK" |

### `app/models/booking.rb`
| Decision | Reason |
|---|---|
| `Data.define`: a booking cannot change | no copies needed, and no thread can see a half-changed booking |
| `contact` is `{type, value}`, with `type` limited to `sms` or `email` | the worker can pick the channel from the booking |
| `status`, `acknowledged?` and `due?` live on the booking | the controller and the worker don't reach into raw data |

### `app/models/booking_store.rb`
| Decision | Reason |
|---|---|
| One lock (Mutex) around every read and write | the check-and-insert is one step, so two requests never get the same code |
| Every call returns a future | async read/write. Callers wait with `.value!` |
| Memory plus a JSON file | simple, no gem, and the retry state survives a restart |
| The file is written, then renamed over the old one | the file is never half-written |
| Save only when something changed | repeated acks and repeated POSTs cause no disk write |
| Undo the change in memory if the save fails | memory and file always match |
| A contact change resets `attempts` and sets the next attempt to now | the new contact is not held back by the old contact's backoff |
| `record_attempt` needs the contact it was sent to, and ignores the result if it changed | a send that finishes after a contact change cannot push back the new contact |
| The same `reservationId` returns the same booking | a client retry never creates a second code, so the guest never gets two confirmations |
| Codes use `a-z0-9` from `SecureRandom` | codes can't be guessed in order, and there are about 60 million of them |

### `app/services/delivery_worker.rb`
| Decision | Reason |
|---|---|
| One background loop is the only sender | a booking can never be sent by two senders at once |
| Wait 1s, 2s, 4s... up to 60s after each failure | an offline device is not hit every second, and a guest who comes back is reached within a minute |
| Never give up | the guest must eventually get the confirmation. After 10 attempts it only logs a warning |
| Keep sending after the guest accepted, until the ack | an accepted message may still be lost before the ack. The device ignores a code it already has |
| `tick` takes the time as an argument | tests use fake times and never wait |
| The booking is read again right before the send | a booking acked or changed after the round started is not sent to the wrong place |
| Errors are caught for each booking | one bad booking never blocks the others |
| A channel that raises counts as "guest unreachable" | the attempt count and the wait still grow |
| A `Queue` wakes the loop | a new booking is sent at once, with no fixed `sleep` delay |

### `app/services/webhook_channel.rb`
| Decision | Reason |
|---|---|
| A webhook: an HTTP POST to the guest's URL | it is a normal way to deliver out-of-band |
| The URL comes from server config, never from the request | a client can't make the server call any address |
| Timeouts of 2 seconds | a dead guest can't freeze the loop |
| Network errors return `false` and don't raise | an unreachable device is a normal case here |
| A small class with one method (`call`) | a test, a real push or an email channel can replace it |

### `app/controllers/fake_guest_controller.rb`
| Decision | Reason |
|---|---|
| A real HTTP receiver, offline at random | the delivery code runs exactly as it would with a real device, and retries are easy to see |
| It remembers each code for each contact it received it on | the guest sees each confirmation once per contact, even if it is sent again |
| The ack is a second call, made after the answer | the device sends the ack back as its own message. It also avoids a deadlock on a busy server |
| The ack goes to `localhost:$PORT`, not to the request's Host header | a client can't choose where the server sends its call |

### `config/initializers/delivery.rb`
| Decision | Reason |
|---|---|
| One store and one worker per process | two stores would have separate memory, and two workers would send everything twice |
| Created after Rails starts (`after_initialize`) | Rails does not allow loading app classes while it is still starting |
| Shared through `Rails.configuration.x` | a built-in place, so no global variable and no extra class |
| The worker starts only under `bin/rails s` | a console, a rake task or the tests don't start a thread that sends HTTP |
