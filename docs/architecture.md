# Architecture

| Place | Content |
|---|---|
| `Core/` | Swift package without UI: data model, storage (SQLite), sync, Google sign-in, statistics |
| `Core/Sources/FakeSheets` | imitation of the Sheets API for tests, with failures on demand |
| `App/` | SwiftUI interface |
| `UITests/` | acceptance scenarios that operate the app in the simulator |
| `Config/App.xcconfig` | defaults; personal values go into `Config/Local.xcconfig` |

## Data rules

- **Disk first, then screen.** A set is stored before its check mark appears. The network is never needed.
- **Every set has a fixed ID.** To sync, the app reads the sheet, adds only what is missing and reads again. A row counts as sent once it has been seen in the sheet, so a lost answer never creates a duplicate.
- **Merging happens per column** between the phone, the sheet and their last common state. Changes to different columns of one row both survive.
- **Plans only grow.** Each change is a new version. A workout remembers its version and its plan at the start, so old logs never change.
- **A swap is for today**, unless "Dauerhaft im Plan" is chosen. Even then it only affects future units.
- **Weights belong to the variant.** Earlier values come only from the same exercise ID.
- **Empty stays empty.** Missing values never become zero, not even in charts.
- **Demo data is separate** and is never sent.
- **The log wins.** Deleted log rows, emptied cells and renamed columns in the sheet erase nothing on the phone. The app writes the values back (`LossTests.swift`).
- **Columns are found by name.** Extra columns in the sheet are left alone.

## The sheet

The tabs are `Exercises`, `Plan`, `Workouts`, `Sets`, `Changes` and `Anleitung`, which holds the rules for the coach. The columns are defined in `Schema.swift`.

## Tests

`scripts/check.sh` runs the core tests, the simulator scenarios and a release build. The scenarios talk to the imitation, never to Google.

## Known limits

- If rows move in the sheet in the moment between the app's read and its write, a correction hits the wrong row. The app notices on the next read and restores its own rows. It cannot restore a row that someone else added in that same moment.
- Logged values can be changed in the sheet, but not removed by emptying a cell. Remove them in the app.
- Syncing happens while the app is open or has just been left, not permanently in the background.
- With a free Apple ID there are no push services and no iCloud, and an installation lasts 7 days.

## Ideas

A Live Activity for the rest timer, Apple Watch, file export, warm-up sets, more languages.
