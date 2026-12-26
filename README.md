# Entertainment Value

Entertainment Value (EVal) is an iPhone app for logging what you watch, read, play and listen to, and for seeing what your entertainment subscriptions cost you per hour of use.

It is built with SwiftUI and SwiftData for iOS 26, with no third-party dependencies and no backend.

## The app

- **Log** is the home tab. A strip of the month's days sits at the top ("October so far"), coloured by what you did most each day, with the month's flower, one petal for each kind of thing. Under it is a row of covers for everything in progress. Tap a cover to log it once: another episode, another 5% or 20 pages of a book, "played", "listened", "read" or "watched". Tapping a plain "played" or "read" again takes it back. Hold a cover to set an episode count, type a percentage or page, choose how long you played, finish something or remove the day. Covers logged today carry a badge ("×2", "43%" or a tick). Below that, each day lists small covers of what you logged with a few words under each ("×2", "→ 43%", "played"), and any notes. Earlier days, and runs of empty days, have a button that opens that day's covers four across so you can fill it in. Finishing something opens a half-star rating dial and an optional one-line note.
- **Recap** looks back on a month. Tap the month card on the Log to open it, and for the first week of a new month a card points to last month's. It shows the month's flower and total time, how many days had anything and the longest run of them, where the time went by medium, the three things you spent most time with, what you finished with its stars, what subscriptions cost per hour (the best value and anything unused), and the notes you wrote.
- **Value** shows what your subscriptions cost per hour you used them this month, a bar split by what each one cost, and each service as a card, cheapest per hour first. Annual plans are spread across twelve months, shared plans count only your share, trials cost nothing, and foreign prices use the exchange rate you entered at the time. Services you paid for and didn't use are marked "Idle". Things you bought outright show what they've cost per hour so far. Hours linked to nothing are listed on their own line, which you can tap to say where they're from. A rating covers every hour of that watch or read-through, not only the day you finished.
- **Library** is a shelf of everything you've added, filtered by status. Titles sit on one line, so every tile is the same height.
- Tapping any item opens its **edit screen**: the title, how a book counts progress (just "read", a percentage or pages), where it's from (a subscription, bought, the library, borrowed, a gift or free), its status and its history. Tap a day to set how long it took, or remove it.
- **+** searches films, TV, books, games, podcasts and albums at once. Anything missing, including classes, gigs and other one-off things under Other, can be added by hand.

There is one log per item per day, plus at most one finish recorded for something done before you started logging. Each records how its time was worked out: measured (you picked a length), derived (from runtime or page count) or estimated (a typical length for the medium, or a reading speed of 40 pages an hour). Logs are linked to a service automatically, using the item's own service first and then the service you last used for that kind of thing. The first time you log something nobody has placed, the app asks where it's from. Hours that are mostly guesses show a "~".

## Requirements

- Xcode 26
- iOS 26

Open `EntertainmentValue.xcodeproj`, choose the `EntertainmentValue` scheme and an iOS 26 simulator, then run.

Film and TV search uses TMDB, and game search uses RAWG. Copy `Configuration/Secrets.xcconfig.local.example` to `Configuration/Secrets.xcconfig.local` and fill in `TMDB_READ_ACCESS_TOKEN` and `RAWG_API_KEY`. Books (Open Library), podcasts (Apple Podcasts) and albums (Apple Music) need no keys, and manual entry always works.

## Tests

The value maths, logging rules and store are covered by unit tests in `EntertainmentValueTests`. Every push runs the build and tests on a macOS runner (`.github/workflows/ios-build.yml`).

## Data

Everything is stored on the device. CloudKit is switched off for now; the model gives every stored property a default so that private sync can be turned on later.

The stored models are versioned (`Store/Schema.swift`), and each new version comes with a migration step, so an update never starts you from scratch. If the library can't be opened, the app says so and offers to try again or to start a new library; starting again moves the old files into a dated "Set aside" folder rather than deleting them.

Every change goes through `Store/Library.swift`. Taps in the app, agents and imports use the same rules: one log per item per day (a backdated finish is kept beside it), each log records who wrote it and whether its service was named or guessed, and agent and import writes (`record`) never guess a service.

## License

Entertainment Value is available under the MIT License.
