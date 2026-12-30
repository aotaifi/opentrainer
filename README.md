# OpenTraining

Less logging. More lifting.

A calm iPhone app for your own strength training. The plan lives in a private Google Sheet, your sets are stored on the phone first and then sent to the same sheet. If you plan with a chat assistant that can read Google Sheets, it can read your log and propose changes there. The app itself contains no AI, no account system and no server.

<p><img src="docs/bilder/heute.png" width="240" alt="Today's workout"> <img src="docs/bilder/saetze.png" width="240" alt="Logging sets"> <img src="docs/bilder/fortschritt.png" width="240" alt="Progress chart"></p>

The screenshots show the built-in demo data. The app's language is German.

## What it does

- **Logs offline.** Every set is on disk before the check mark appears. Syncing again never creates duplicates.
- **Knows no fixed split.** Workouts, exercises and names come from your sheet or from you.
- **Never rewrites the past.** Plans only gain new versions, and each workout keeps the plan it started with.
- **Swaps for today** by default, or for future units if you say so. Weights are only compared within the same exercise variant.
- **Proposals stay proposals** until you accept them in the app.
- **Sees one sheet only.** It uses Google's `drive.file` scope, which covers just the files the app created.

## Get started

You need a Mac with Xcode 27 or later, an iPhone with iOS 18 or later, a free Apple ID and, for syncing, a Google account.

```bash
git clone https://github.com/aotaifi/opentrainer.git
cd opentrainer
cp Config/Local.example.xcconfig Config/Local.xcconfig
```

Put your own bundle ID into `Config/Local.xcconfig`, open `OpenTraining.xcodeproj` and run it in the simulator. The demo data and offline logging work right away. [docs/setup.md](docs/setup.md) explains Google and the iPhone.

## More

- [Set up Google and your iPhone](docs/setup.md)
- [Text for your coach chat](docs/coach.md)
- [How it is built, data rules and known limits](docs/architecture.md)
- [Contributing](CONTRIBUTING.md)

OpenTraining is not medical advice and is not affiliated with Google, Apple or any chat assistant.

[MIT license](LICENSE)
