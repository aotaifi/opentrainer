# Setup

Google and the iPhone can be set up separately. Without Google, the app keeps everything on the phone and sends it once a sheet is connected.

First copy the settings file and enter a bundle ID that is unique to you, for example `com.yourname.opentraining`:

```bash
cp Config/Local.example.xcconfig Config/Local.xcconfig
```

## 1. Google (once, free)

In the [Google Cloud Console](https://console.cloud.google.com/), with the Google account the app should use:

1. Create a [project](https://console.cloud.google.com/projectcreate).
2. Enable the [Google Sheets API](https://console.cloud.google.com/apis/library/sheets.googleapis.com).
3. Set up the [sign-in screen](https://console.cloud.google.com/auth/overview). If Google offers the audience **Personal**, choose it: only your account can sign in, and the sign-in does not expire after 7 days. It can only be chosen at this point ([Google's help](https://support.google.com/cloud/answer/15549945)). Otherwise choose **External** and add your own account as a **test user**.
4. Under **Clients**, create a client of type **iOS** with your bundle ID.
5. Enter the client ID, which ends in `.apps.googleusercontent.com`, as `GOOGLE_CLIENT_ID` in `Config/Local.xcconfig`. There is no client secret.

Install the app again, then open its settings: **Mit Google anmelden**, then **Neue Tabelle anlegen**.

**External apps in testing** are signed out after 7 days. The app keeps logging and shows **Bei Google neu anmelden** on the first tab. After signing in, it sends everything that was waiting. To avoid this, publish the app in the console. Google asks for a homepage and a privacy policy for that.

A sheet belongs to the Google project that created it. If you switch projects, the app starts a new sheet and copies everything on the phone into it.

## 2. iPhone

Sign in to Xcode with your Apple ID (Settings > Accounts), connect the iPhone, unlock it and turn on Developer Mode (Settings > Privacy & Security). Commit your working copy, then:

```bash
scripts/check.sh
```

```bash
scripts/install-iphone.sh
```

The first script tests the committed version and marks it with the local tag `checked`. The second installs exactly that version. The very first time, it can be easier to run the app from Xcode once, so that Xcode registers the phone. If iOS does not trust the app, allow it under Settings > General > VPN & Device Management.

With a free Apple ID, an installation opens for 7 days. Your Mac can renew it by itself, over Wi-Fi or cable:

```bash
scripts/auto-renew.sh on
```

It checks every hour and installs when fewer than 4 days are left or a newer checked version exists. It installs over the old app, so your data stays, and it waits while the app is open. In the last 2 days, the Mac notifies you if renewing fails, and the app shows how long it will still open. Use `status` to see where things stand and `off` to remove the job.

Do not delete the app while changes are still waiting to be sent. The app's settings show how many there are.

## 3. Coach chat (optional)

1. Connect Google Drive in your chat assistant, with the same Google account.
2. Copy the text from [coach.md](coach.md) and the link to your sheet into the chat. Think about what you share: the assistant can read the whole sheet.
3. Enter the chat's link in the app's settings under **Coach**.
