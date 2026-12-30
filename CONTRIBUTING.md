# Contributing

Issues, forks and pull requests are welcome. For a larger change, please open an issue first.

1. Install [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.
2. The Xcode project is generated from `project.yml`. After adding a file, run `xcodegen generate` and commit the result.
3. Run `scripts/check.sh` before you open a pull request. It runs the core tests, the simulator scenarios and a release build in about 3 minutes. It needs a simulator named "iPhone 18 Pro"; choose another with `DESTINATION='platform=iOS Simulator,name=…'`. On a busy Mac, use `WORKERS=1` to run one scenario at a time.

## What to keep in mind

- Losing a logged set is the worst bug this app can have. Changes to storage or sync need a test, see `LossTests.swift`.
- Read the data rules in [docs/architecture.md](docs/architecture.md) before changing plans, sync or the sheet's columns.
- Keep the screens calm: little text, one main action.
- Missing values stay empty. The app never invents numbers or records.

## Keep private things private

Your bundle ID, Google client ID, team ID and chat link belong in `Config/Local.xcconfig`, which git ignores. Never commit real training data, sheet links, tokens or screenshots of your own log. Use the demo data for screenshots.
