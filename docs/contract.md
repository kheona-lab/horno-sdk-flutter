# What every Horno SDK does

The same behaviour in every language: [horno-sdk-js](https://github.com/kheona-lab/horno-sdk-js) and this repository.
A change here is made in both.

## Calls

| Call | Endpoint | Key |
|---|---|---|
| track, screen / page | `POST /api/v1/events` `{events: [...]}` | Collect only |
| identify | `POST /api/v1/identify` | Collect only |
| lists subscribe / unsubscribe | `POST /api/v1/lists/subscribe`, `/unsubscribe` | Write |
| lists of / all | `POST /api/v1/lists/of`, `GET /api/v1/lists` | Read |
| messages record | `POST /api/v1/messages` | Write |
| forms link | `POST /api/v1/form-links` | Write |

An email never travels in an address: customers are named in the body.

## Queue

- Events and identifications wait in one queue, in the order they happened. Identifications are sent alone, in their
  place; events in batches of at most 100.
- Sent when `flushAt` items wait (20), on a timer, when the page or the app is hidden, and on shutdown.
- One send at a time: a second flush waits for the first, then reports its result.
- Each event has an id (a UUID unless given): Horno keeps one copy of an event sent twice.
- At most `maxQueue` items (1000); past it, the oldest are dropped and `onError` says how many.

## Failures

- Unreachable, 429 or 5xx: kept, tried again after 1 s, doubling to 60 s. A flush asked by hand (`now` in Dart, the
  page being hidden in a browser) goes anyway.
- Any other refusal, or an answer the SDK does not know: that batch is dropped and `onError` is told. Never thrown from
  `track` or `flush`.
- Server calls (lists, messages, forms) throw the error, with Horno's status and whether it may pass.

## Device, person, consent

- On a device: an anonymous id, kept. `identify` is remembered there and names the following events. `reset` forgets
  the person and makes a new device id.
- On a server: no device id; every event names its customer, or is refused with a message.
- `pending`: kept in memory only, nothing written, nothing sent. `granted`: written and sent. `denied`: what waited is
  dropped, the stored queue erased, a new device id is made and never written.
- Stored state is per Horno address and key, and read back defensively: anything unreadable is left out.

## Naming itself

`<sdk>/<version> (<runtime>)` in `User-Agent`, or `X-Client` in a browser: never a user id, an email or a key.
