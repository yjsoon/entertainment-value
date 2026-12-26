# Entertainment Value data format

This is the file Entertainment Value imports and exports. It lets an agent, a script or another app add to your library, and lets you take your whole library out. Import and export are being built now; this guide is the format they use.

A file is plain JSON, UTF-8, saved with a `.json` extension. You open it in the app from Files, AirDrop or the share sheet. The app shows what it will change ("adds 28 items and 41 logs, skips 2 already in your library") before it changes anything.

## Rules that never change

- **Import only adds and fills in.** It never deletes an item, a log, a service or a purchase, and never clears a value you already have.
- **Importing the same file twice changes nothing the second time.** Everything carries a stable `id`, and the matching rules below are written so a re-run finds what the first run made.
- **One log per item per day.** A second log for the same item on the same day is merged into the first, not added beside it.
- **Unknown values are refused, not guessed.** An item whose `kind` the app doesn't know (say `"audiobook"`) is skipped and listed in the preview. It is never stored as a film.
- **Every hour says how it was worked out.** Real timings (Steam playtime, Kindle, Overcast) are `measured`. Hours from a runtime or page count are `derived`. Typical lengths, and anything carried over from Sofa, are `estimated`.
- **Every imported log says who paid for it.** The app's habit of linking a log to the service you used last is switched off for imports, so a file can't quietly put a year of watching on the wrong subscription.

## The file

```json
{
  "format": "entertainment-value",
  "version": 1,
  "exportedAt": "2026-12-25T10:00:00+08:00",
  "writtenBy": { "kind": "agent", "name": "Amp" },
  "services": [],
  "items": []
}
```

| Field | Required | Meaning |
|---|---|---|
| `format` | yes | Always `"entertainment-value"`. |
| `version` | yes | `1`. The app refuses a file with a version newer than it knows. |
| `exportedAt` | no | When the file was written, ISO 8601 with an offset. |
| `writtenBy` | yes on import | Who made the file. `kind` is `"agent"` or `"import"` (a converted export from another app, such as Sofa). `name` is free text, such as `"Amp"` or `"Sofa export, Dec 2026"`. The app's own exports say `"you"`. |
| `services` | no | Subscriptions and shops. |
| `items` | no | Films, shows, books, games and so on, each with its logs and purchases. |

The app ignores fields it doesn't recognise, so a later version can add fields without breaking older files. It does not ignore values it doesn't recognise in the fields below: those are refused.

### Dates, money and IDs

- A **day** is a local calendar date, `"2026-12-25"`, with no time zone. Logs are kept per day, so this is what matters.
- A **moment** is ISO 8601 with an offset, `"2026-12-25T21:30:00+08:00"`. Only exports carry moments; an import never needs one.
- **Money** is a string so it doesn't lose pennies: `"15.98"`. Currencies are ISO 4217 codes such as `"SGD"` or `"USD"`.
- **IDs** are UUIDs, such as `"6f1c2a0e-6f0b-4b0e-9f0d-3c1b2a7e9d41"`. An agent makes them once and keeps them, so a corrected file updates what the first one added. If an import leaves an `id` out, the app makes one, but then re-running the file relies on the softer matching rules.

## Services

```json
{
  "id": "0b8f3c52-2f37-4c38-9a5e-3c3e7b1f6d10",
  "name": "Netflix",
  "kind": "subscription",
  "mainKind": "tv",
  "cycle": "monthly",
  "share": 0.25,
  "startedOn": "2024-03-14",
  "cancelledOn": null,
  "trialEndsOn": null,
  "prices": [
    { "from": "2024-03-14", "amount": "19.98", "currency": "SGD", "homeRate": "1" },
    { "from": "2025-07-01", "amount": "22.98", "currency": "SGD", "homeRate": "1" }
  ]
}
```

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | Logs and purchases point at this. |
| `name` | yes | As you'd say it. |
| `kind` | no | `subscription` (charges on a cycle) or `shop` (where you buy things once). Default `subscription`. |
| `mainKind` | no | The medium it's mostly used for, one of the item kinds below. Colours its amounts. |
| `cycle` | no | `monthly`, `quarterly` or `annual`. Default `monthly`. |
| `share` | no | Your fraction of the price, from above 0 to 1. `0.25` is one of four on a family plan. Default `1`. |
| `startedOn`, `cancelledOn`, `trialEndsOn` | no | Days. |
| `prices` | no | Each price from the day it started. `homeRate` turns the price into your home currency at the time, so `"1"` when it's already in it. |

A file may list a service only to point at one you already have: `{ "id": "…", "name": "Netflix" }` is enough. The app matches it to an existing service by `id`, then by name, ignoring case. A matched service only gains prices for days it has no price on; nothing else about it changes.

## Items

```json
{
  "id": "a3d0c1f4-4c4e-4a39-8b3c-0d7e5b0f1a22",
  "kind": "tv",
  "title": "Andor",
  "creator": "Tony Gilroy",
  "year": 2022,
  "ref": { "provider": "tmdb", "id": "83867" },
  "artworkURL": "https://image.tmdb.org/t/p/w500/….jpg",
  "runtimeMinutes": 45,
  "pageCount": null,
  "seasonCount": 2,
  "progressMode": null,
  "status": "active",
  "label": "Watchlist",
  "position": { "season": 2, "episode": 3 },
  "paid": { "via": "service", "service": "0b8f3c52-2f37-4c38-9a5e-3c3e7b1f6d10", "guessed": false },
  "logs": [],
  "purchases": []
}
```

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | Stable ID, as above. |
| `kind` | yes | `film`, `tv`, `book`, `comic`, `game`, `podcast`, `music` or `other`. Anything else is refused. `music` is usually an album; `other` is anything that fits nowhere else. Older versions of the app refuse `music` and `other`. |
| `title` | yes | |
| `creator` | no | Author, director, studio or host. |
| `year` | no | Release year. Helps matching. |
| `ref` | no | The catalogue it came from: `provider` is `tmdb`, `openLibrary`, `appleBooks`, `rawg`, `applePodcasts`, `appleMusic` or `rss`, and `id` is that catalogue's ID as a string. Give it whenever you know it; it's the most reliable match. |
| `artworkURL` | no | A public `https` image. Anything else is dropped. |
| `runtimeMinutes` | no | A film's runtime, a typical episode for TV and podcasts, or an album's length. |
| `pageCount`, `seasonCount` | no | |
| `progressMode` | no | Books and comics only: `read` (just "read"), `percent` or `pages`. Default `percent`. |
| `status` | no | `planned`, `active`, `finished` or `shelved`. The app works status out from the logs, so this only counts for an item with no logs, or for `shelved`. |
| `label` | no | One list name carried over from elsewhere, such as Sofa's `"Watchlist"` or `"Comfort rewatches"`. Kept as is. |
| `position` | no | TV and podcasts: the last episode watched, `{ "season": 2, "episode": 3 }`, for when there's no episode-by-episode history. |
| `paid` | no | How this item is usually paid for. See "Who paid" below. Logs without their own `paid` use this one. |
| `logs` | no | Its days. See below. |
| `purchases` | no | One-off buys. See below. |

### How items are matched

The app looks for an existing item in this order and stops at the first hit:

1. The same `id`.
2. The same `kind` and `ref` (provider and ID).
3. The same `kind` and title, ignoring case, spacing and punctuation, with the same `year`. If either side has no year and exactly one item matches, that's the match. If several do, the item is listed in the preview as unclear and skipped, so you can sort it out.

A matched item only gains values it doesn't have yet (a missing year, runtime or artwork). Its title, kind and anything you've set stay as they are. An unmatched item is added.

## Logs

A log is one item on one day.

```json
{
  "id": "e2b0b3a6-0f63-4d0a-8f4c-6f8e5f4b2c11",
  "day": "2026-12-20",
  "kind": "episode",
  "count": 2,
  "season": 2,
  "episode": 3,
  "minutes": 96,
  "durationSource": "measured",
  "writtenBy": "agent",
  "paid": { "via": "service", "service": "0b8f3c52-2f37-4c38-9a5e-3c3e7b1f6d10", "guessed": false }
}
```

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | Stable ID. |
| `day` | yes | The day it happened. |
| `kind` | yes | `episode` (TV and podcasts), `progress` (reading), `session` (playing, listening to an album, anything under `other`, or part of a film) or `finished`. |
| `count` | no | Episodes that day. Default `1`; `0` on a finish that adds no episodes. |
| `season`, `episode` | no | The last episode reached that day. |
| `page` | no | Books in pages: the page reached. |
| `percent` | no | Books in percent: where you got to, 0 to 100. |
| `minutes` | no | How long. Leave it out and the app works it out the way it does for a tap (from the runtime, page count or a typical length). |
| `durationSource` | with `minutes` | `measured`, `derived` or `estimated`, as described at the top. |
| `rating` | no | `finished` logs only. Half stars from `0.5` to `5`. A rating covers that whole watch, read or playthrough. |
| `note` | no | One line. A note starting with a quotation mark shows as a quote. |
| `backdated` | no | `true` for something finished before you started logging. It carries no hours and stays out of the day-by-day views. Give the real `day` it was finished if you know it. |
| `dayIsApproximate` | no | `"month"` or `"year"` when only that much of the date is known, as with old Sofa history. Use the first day of that month or year. |
| `writtenBy` | no | `you`, `agent` or `import`. On import it defaults to the file's `writtenBy.kind`; a file can't claim `you`. |
| `paid` | no | Who paid for this day. Defaults to the item's `paid`. |
| `at` | export only | The moment it was logged. |

For a typical length, the app uses 110 minutes a film, 45 an episode, 60 a gaming session or anything under `other`, the album's length for a listen (45 if unknown), 30 a plain "read", and reading speeds of 40 pages an hour for books and 120 for comics.

### Who paid

`paid` says what a log's hours count against:

| `via` | Meaning |
|---|---|
| `service` | A subscription. `service` is the `id` of a service in this file. |
| `bought` | Bought outright. Pair it with a purchase on the item. |
| `library`, `borrowed`, `gift`, `free` | Cost nothing. |
| `unknown` | Not known. The app leaves the log unlinked rather than guess. |

`guessed` is `true` when the agent inferred it (Andor is on Disney+, so probably Disney+) and `false` when it came from you or the source data. The Value tab can then point out guessed links for you to confirm.

A log or item from an import must have a `paid`, even if it's `unknown`; a log with none anywhere is refused. The service counted is the one running on the log's day, not today.

### How logs are merged

1. **The same `id`:** the file's version replaces the log, since it's a corrected copy of the same record.
2. **The same item and day, different `id`:** the two are combined into the one log for that day:
   - `finished` wins over any other kind.
   - The larger `count`, `page` and `percent` win. They are not added together, so re-running a file doesn't double them.
   - For `minutes`, `measured` beats `derived`, which beats `estimated`. With the same source, the larger number wins.
   - A `rating`, `note` or `paid` fills in only where the existing log has none.
3. **Otherwise** the log is added.

A backdated finish matches only another backdated finish of the same item on the same day.

## Purchases

```json
{ "id": "5d1a2b3c-4d5e-4f60-8a7b-9c0d1e2f3a05", "day": "2025-11-28", "amount": "69.90", "currency": "SGD", "homeRate": "1", "service": "1e2d3c4b-5a69-4788-9a0b-c1d2e3f4a506" }
```

`service` is optional and points at a shop in `services`, such as Steam. A purchase is matched by `id`, then by the same item, day and amount.

## Checks before import

The whole file is refused if it isn't valid JSON, `format` is wrong, or `version` is newer than the app knows.

Single records are skipped, and listed in the preview with the reason, when:

- an item's `kind`, `status` or `progressMode`, or a log's `kind`, `durationSource` or `paid.via`, isn't one of the values above;
- a day isn't a real date, or is in the future;
- `minutes` is negative, or given without `durationSource`;
- `percent` is outside 0 to 100, or `rating` isn't a half step from 0.5 to 5;
- `paid` names a service that isn't in the file and isn't in the app;
- a match is unclear, as described under items.

## Notes for agents

- Read an export first when you can. It has the real IDs, so your file updates what's there instead of relying on title matching.
- Make IDs once and reuse them every time you write the same record.
- Only say `measured` when the minutes are real timings from somewhere. Converted history from apps that don't time anything, Sofa included, is `estimated`.
- Never invent `paid`. Use `unknown`, or set `guessed: true`.
- Put a rating on the `finished` log it belongs to. For something finished long ago, write a `backdated` finish with the rating on it.
- Keep a file to one job ("Kindle reading for 2026", "Sofa history") so the preview is easy to check.

## A complete example

```json
{
  "format": "entertainment-value",
  "version": 1,
  "writtenBy": { "kind": "agent", "name": "Amp" },
  "services": [
    { "id": "7a9c1e8e-2b51-4d1e-9a51-1c5c7f0e3b01", "name": "Kindle Unlimited" }
  ],
  "items": [
    {
      "id": "2f5e0c7b-8b7c-4e43-a8de-4d2d3b9f8a10",
      "kind": "book",
      "title": "Piranesi",
      "creator": "Susanna Clarke",
      "year": 2020,
      "pageCount": 272,
      "paid": { "via": "service", "service": "7a9c1e8e-2b51-4d1e-9a51-1c5c7f0e3b01", "guessed": false },
      "logs": [
        { "id": "c0e1f0a4-6a4e-4b6b-9a3e-0b5c1f2d3e01", "day": "2026-12-18", "kind": "progress", "percent": 38, "minutes": 52, "durationSource": "measured" },
        { "id": "c0e1f0a4-6a4e-4b6b-9a3e-0b5c1f2d3e02", "day": "2026-12-21", "kind": "finished", "minutes": 140, "durationSource": "measured", "rating": 4.5, "note": "\"The Beauty of the House is immeasurable.\"" }
      ]
    },
    {
      "id": "9b3f6d2e-1c4a-4f7e-8d2b-5a6c7e8f9a03",
      "kind": "film",
      "title": "Paddington 2",
      "year": 2017,
      "ref": { "provider": "tmdb", "id": "346648" },
      "paid": { "via": "unknown" },
      "logs": [
        { "id": "d4a5b6c7-8e9f-4a0b-9c1d-2e3f4a5b6c04", "day": "2019-01-01", "dayIsApproximate": "year", "kind": "finished", "backdated": true, "rating": 5 }
      ]
    }
  ]
}
```

This adds Piranesi, read on Kindle Unlimited over two days and rated four and a half stars, and Paddington 2, watched some time in 2019 before you started logging, with five stars and no hours.
