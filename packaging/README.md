# Packaging

CI builds every package on each push. **A release is made by raising the
version**: when `main` has an `app/pubspec.yaml` version with no tag yet
(after a pull request such as "Release 0.4.2" is merged), that run builds
the release-signed packages, creates the tag (`v0.4.2`) on that commit and
publishes the GitHub release with them. Nothing to tag by hand.

| Platform | Package | Built by |
| --- | --- | --- |
| Android (GitHub) | `citusmail-<version>.apk` (arm64, nearly every phone), `citusmail-<version>-armeabi-v7a.apk`, `citusmail-<version>-x86_64.apk` | `flutter build apk --release --flavor github --split-per-abi` |
| Android (Google Play) | `citusmail-<version>.aab` | `flutter build appbundle --release --flavor play` |
| Linux | `citusmail_<version>-<build>_amd64.deb` | `packaging/linux/build-deb.sh` |
| Linux | `citusmail-<version>.flatpak` | `packaging/flatpak/build-flatpak.sh` |
| Windows | `citusmail-setup-<version>.exe` | `packaging/windows/citusmail.iss` (Inno Setup) |
| Windows (Microsoft Store) | `citusmail-<version>.msix` (x64, unsigned) | `packaging/windows/build-msix.ps1` (MakeAppx) |

The release also has `SHA256SUMS`. The Android files are signed with the
same key and built with the same `--dart-define`s; the `.aab` is the one
to upload to Google Play (see [Google Play](#google-play) below). The
APK comes in one file per processor type (a third of the size of one
carrying all three): the arm64 one has the plain name and is the one
the website links to; `armeabi-v7a` is for 32-bit phones from before
about 2016 and `x86_64` for emulators and Chromebooks.

To release:

1. Raise `version:` in `app/pubspec.yaml` (`0.4.1+8` to `0.4.2+9`: the
   number after `+` must always go up, Android needs it) and add the
   release to `packaging/linux/com.fluminaris.citusmail.metainfo.xml`.
2. Merge that to `main`. The CI run on `main` releases it.

Pushing a version tag by hand still works. The tag must be on a commit
whose version matches it (`v0.4.2` needs `version: 0.4.2+N`); CI stops
otherwise, before building anything.

## Android release signing

Android only updates an app with one signed by the same key, so the
release key must be kept safe and backed up. It never goes into the
repository (`*.jks` and `key.properties` are git-ignored).

The upload key is `keys/citusmail-release.jks` (alias `upload`, RSA 4096).
Its password lives only in the system keychain:

```bash
secret-tool lookup service citusmail-release account upload-key
```

Google Play holds the app signing key (Play App Signing); this is the
upload key. Back up the `.jks` file and its password somewhere safe and
offline. If it is lost, Google support can reset the upload key, but
that takes days.

**Google Play bundle**: every release has `citusmail-<version>.aab`,
built by CI with the same key. To build one locally,
`packaging/android/build-aab.sh` writes
`build/packages/citusmail-<version>.aab` (the `play` flavor), signed with
the upload key. Raise the build number (`version: x.y.z+N` in
`app/pubspec.yaml`) before each upload: Play refuses a version code it
has seen.

**Outlook sign-in** needs the app's registration with Microsoft (free):
in the [Microsoft Entra admin center](https://entra.microsoft.com), App
registrations > New registration:

- Supported accounts: *personal Microsoft accounts and accounts in any
  organizational directory*.
- Platform *Mobile and desktop applications*, redirect URIs
  `http://127.0.0.1` (desktops; any port is allowed) and
  `com.fluminaris.citusmail://oauth` (Android).
- Authentication: *Allow public client flows* = Yes. No client secret.
- API permissions (delegated): `IMAP.AccessAsUser.All`, `SMTP.Send` and
  `offline_access`.

Its *Application (client) ID* is public. Builds take it as
`--dart-define=CITUSMAIL_MS_CLIENT_ID=<id>`; `build-aab.sh` passes
`$CITUSMAIL_MS_CLIENT_ID` on, and CI takes it from the repository variable
of that name (below). Without it, Outlook users can enter their own client
ID during setup: the same registration in their own Entra directory (the
app shows the steps).

**Gmail in public builds** connects with an app password (a guided
setup in the app), not with Google sign-in: Google sign-in asks for the
restricted scope `https://mail.google.com/`, which a public app may only
use after Google's verification and a paid security assessment every
year. Google sign-in is compiled in but hidden unless the build sets
`--dart-define=CITUSMAIL_GOOGLE_SIGN_IN=true`. **Release builds (CI and
`build-aab.sh`) never set it.** Testers who want to try Google sign-in
build their own copy:

```sh
cd app
flutter run --dart-define=CITUSMAIL_GOOGLE_SIGN_IN=true \
  --dart-define=CITUSMAIL_GOOGLE_CLIENT_ID=<id> \
  --dart-define=CITUSMAIL_GOOGLE_CLIENT_SECRET=<secret>
```

(without the client ID, they enter their own during setup). There the app
password guide stays the default, with "Sign in with Google (testers)"
under it. Gmail accounts already signed in with Google keep working in
any build while their sign-in renews (with the client ID the build
carries); when it can't, the app asks them to reconnect with an app
password.

**Google sign-in** (Gmail, tester builds) needs a Google Cloud project (free): in the
[Google Cloud console](https://console.cloud.google.com/apis/credentials):

- Turn on the Gmail API.
- OAuth consent screen: *External*, with the scope
  `https://mail.google.com/`. While the app is in *Testing*, only listed
  test users can sign in, and Google ends their sign-in after 7 days.
  Publishing for everyone needs Google's verification, including a
  security assessment for this (restricted) scope.
  In the verification form, describe the optional AI assistant: with
  the user's own API key and only after they turn a feature on, the
  email or conversation they ask about (for example "Summarise") is sent
  from their device to the AI provider they chose (Anthropic, OpenAI,
  Meta, or their own endpoint), one request at a time, to show them the
  result. It is a user-facing feature they start and can turn off; no
  Gmail data reaches the developer or is used for advertising, and the
  app trains no models (the provider's own terms apply to what it
  receives). The privacy policy says this under "Google user data"
  (Limited Use).
- Credentials > Create OAuth client ID > *Desktop app*. The redirect is
  `http://127.0.0.1` on any port; Android uses the same loopback
  receiver, because Google no longer allows custom app links for new
  clients.

Builds take `--dart-define=CITUSMAIL_GOOGLE_CLIENT_ID=<id>` and
`--dart-define=CITUSMAIL_GOOGLE_CLIENT_SECRET=<secret>`; `build-aab.sh`
passes both on. Google calls the secret of a desktop client "not treated
as a secret": every copy of the app carries it. Without them, a tester
build offers Gmail users to enter their own client ID instead (the same
steps, in their own project). Release builds still pass the client ID, so
accounts that signed in with Google in an earlier version can renew.

**Google Safe Browsing** (optional link checks, off until the user turns
them on) needs a Google API key with the Safe Browsing API enabled, passed
as `--dart-define=CITUSMAIL_SAFE_BROWSING_KEY=<key>` (`build-aab.sh`
passes it on). Without it, users who turn the checks on enter their own
key. Restrict the key to the Safe Browsing API in the Cloud console.

**Other local release builds**: either the same environment variables as
CI below, or a git-ignored `app/android/key.properties`:

```properties
storeFile=/path/to/Fmail/keys/citusmail-release.jks
storePassword=...
keyAlias=upload
keyPassword=...
```

**CI**: add these secrets, either as repository secrets (Settings → Secrets
and variables → Actions) or in an environment named `release` (Settings →
Environments), where only the signed Android build of a version tag
(`build-android-release`) can read them:

| Secret | Value |
| --- | --- |
| `CITUSMAIL_KEYSTORE_BASE64` | output of `base64 -w0 ~/citusmail-release.jks` |
| `CITUSMAIL_KEYSTORE_PASSWORD` | the store password |
| `CITUSMAIL_KEY_ALIAS` | `upload` |
| `CITUSMAIL_KEY_PASSWORD` | the key password |
| `CITUSMAIL_GOOGLE_CLIENT_SECRET` | Google desktop client secret (optional) |
| `CITUSMAIL_SAFE_BROWSING_KEY` | Safe Browsing API key (optional) |

Signing secrets saved under the app's former names (`FMAIL_KEYSTORE_BASE64`,
`FMAIL_KEYSTORE_PASSWORD`, `FMAIL_KEY_ALIAS`, `FMAIL_KEY_PASSWORD`) still work.

And these repository **variables** (same page, *Variables* tab): the client
IDs are public, so they need not be secrets. Every CI build (APK, Linux,
Windows) passes all four to `flutter build` as `--dart-define`; any left
empty means users bring their own.

| Variable | Value |
| --- | --- |
| `CITUSMAIL_MS_CLIENT_ID` | Microsoft Entra Application (client) ID |
| `CITUSMAIL_GOOGLE_CLIENT_ID` | Google desktop client ID |

A tagged release fails rather than publishing a debug-signed APK. Builds
without a key (local, pull requests) are signed with the debug key: fine
for testing, never for distribution.

## Android background mail

- **Periodic check** (default, both flavors): WorkManager runs the app's
  Dart sync code in a background engine about every 5 minutes when online
  (a chain of one-off checks, with a 15-minute periodic check as a safety
  net).
- **Instant mail** (Settings, on unless turned off; both flavors): a
  foreground service keeps
  an IMAP IDLE connection; Android requires its permanent "Citusmail is
  connected" notification (a silent, minimum-importance channel). Type
  `specialUse` (no other type fits a mail push connection; `dataSync` is
  limited to 6 hours a day on Android 15). It restarts after a reboot
  when on. New inbox mail arrives through IDLE; every folder is synced
  every 30 minutes (not every 5, as in the app), and the periodic check
  then looks at the inboxes only, to save battery. Once
  per install the app asks Android's one-tap "run in the
  background" question (`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`), since
  without a push server of ours nothing else can keep the connection
  while the phone sleeps.

Debug builds accept two test switches (release builds ignore them):

```bash
adb shell am start -n com.fluminaris.citusmail/.MainActivity --ez citusmail.checkNow true
adb shell am start -n com.fluminaris.citusmail/.MainActivity --ez citusmail.instant true
```

## Android flavors: GitHub and Google Play

The Android app has two product flavors (`app/android/app/build.gradle.kts`),
so every Android build needs `--flavor`:

| Flavor | Built as | Goes to | Instant mail |
| --- | --- | --- | --- |
| `github` (default in Android Studio) | `citusmail-<version>.apk` (+ one per other processor type) | GitHub releases | yes |
| `play` | `citusmail-<version>.aab` | Google Play | yes (declared in Play Console) |

The two builds are the same app today. Instant mail is a foreground
service of type `specialUse`, which Google Play reviews by hand: the Play
build needs the declaration below (Foreground service declaration). The
flavors stay so the Play build can differ again if Play ever asks.

`packaging/android/check-play-bundle.sh <file.aab>` reads the bundle's
manifest and fails if Instant mail (its service, the special-use
permission and type, the boot receiver) or WorkManager's check is
missing. CI runs it on every Android build, and checks that each GitHub
APK has Instant mail too.

Outputs of a flavored build: `app/build/app/outputs/flutter-apk/app-<abi>-github-release.apk`
(`arm64-v8a`, `armeabi-v7a`, `x86_64`, with `--split-per-abi`; one
`app-github-release.apk` without it) and
`app/build/app/outputs/bundle/playRelease/app-play-release.aab`.

## Google Play

Upload `citusmail-<version>.aab` from the GitHub release (or from
`build-aab.sh`), never the APK. Play App Signing re-signs it with Google's
key, so the Play app and the GitHub APK cannot update each other:
switching between them means uninstalling first.

### Automatic upload to internal testing

Each release also goes to Play's **internal testing** track by itself:
CI's "Publish to Google Play (internal testing)" job runs after the
GitHub release and uploads the bundle with
`packaging/android/upload-play.py` (Python's standard library and
openssl only, so no third-party code sees the key). Once set up:

1. **Service account**: in Google Cloud, a service account with a JSON
   key, and the Google Play Android Developer API enabled in the same
   project.
2. **Its access in Play Console**: Users and permissions > Invite new
   users > the service account's email (`...@...iam.gserviceaccount.com`),
   with the app's **Release apps to testing tracks** permission (and
   **View app information**). It can take a few minutes to work.
3. **The key in GitHub**: Settings > Environments > release (or Secrets
   and variables > Actions) > new secret `CITUSMAIL_PLAY_SERVICE_ACCOUNT_JSON`
   holding the whole JSON key file. Without it the job just says it
   skipped the upload.
4. **The first bundle by hand**: Google only accepts API uploads for an
   app that already has one uploaded in Play Console.

While the app has never been published, Google only takes **draft**
releases; the script then makes a draft by itself, to roll out in
Play Console (Testing > Internal testing). After that, releases go out
to internal testers straight away. Set `PLAY_TRACK` or
`PLAY_RELEASE_STATUS` on the job to change the track or keep drafts.

Play Console checklist (closed or open testing):

- **App signing**: Play App Signing on; the key in the CI secrets is the
  upload key (above).
- **Privacy policy**: `https://citusmail.fluminaris.com/privacy-policy`
  (also in the app: Settings > About > Privacy policy).
- **Data safety**: no data collected, no data shared. Data is encrypted
  in transit (TLS to the user's own mail servers) and stored encrypted on
  the device; users can delete it (remove an account, or uninstall). Mail
  goes only to the mail servers the user sets up. The optional outside
  checks (Google Safe Browsing, VirusTotal, under Settings > Advanced) are
  off until the user turns them on and send only what the privacy policy
  lists; read Play's data safety help on user-initiated transfers to
  confirm "not shared" still fits before submitting.
- **Data safety, AI assistant**: optional and off by default; with the
  user's own API key, the email or conversation the user asks about is
  sent from the device straight to the AI provider the user chose
  (Anthropic, OpenAI, Meta, or an address the user typed), only when the
  user taps the feature, after a one-time confirmation that names the
  provider. Play treats a transfer the user starts, expecting the data to
  go to that service, as not "shared"; nothing reaches the developer, so
  nothing is "collected". If Play asks anyway, declare "Emails" as
  shared, optional, for "App functionality", user-initiated, encrypted
  in transit (TLS).
- **Camera permission**: used only by "Send accounts to a computer", to
  scan the QR code the desktop app shows; Android asks when the scanner
  first opens. Nothing is recorded, stored or sent. In Data safety, the
  account transfer is user-initiated, device to device on the user's own
  network, end-to-end encrypted, and reaches no server: not "collected"
  or "shared". The camera plugin's microphone and storage permissions are
  removed in the manifest; check the bundle has no RECORD_AUDIO.
- **Content rating**: fill in the questionnaire. It is an email app, so
  users can exchange messages with other people (with addresses they
  choose); no ads, no purchases, no location.
- **Target audience**: 13 and over. Not designed for children.
- **Ads**: no ads.
- **App access** (sign-in for reviewers): give a test mail account the
  reviewers can add with an **app password** (for example a Gmail or
  Fastmail test account with an app password, or a mailbox on your own
  server), with the steps: Add account > enter the address > enter the
  app password. Don't give a password that opens anything else.
- **Foreground service declaration** (App content > Foreground service
  permissions): the bundle has `FOREGROUND_SERVICE_SPECIAL_USE` for
  Instant mail. Declare:
  - Type: **Special use**.
  - Description, for example: "Instant mail (on by default, can be
    turned off in Settings): the app keeps one connection to the user's
    own mail server (IMAP IDLE) so new mail and sign-in codes arrive
    immediately. The app has no server of its own, so it cannot use push
    messages; this connection is the only way to deliver mail at once.
    Android shows a permanent notification while it runs, and the user
    can turn it off at any time. No other foreground service type fits:
    dataSync is limited to 6 hours a day, and the connection carries no
    data until mail arrives."
  - A short video: the "Citusmail is connected" notification, an email
    arriving while the app is closed, and Settings > Instant mail where
    it can be turned off.
- **Battery optimization exemption**: the app asks Android's one-tap
  dialog (`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`). Play allows it when the
  app's core function needs it and Firebase push can't be used; if Play
  asks, the reason is the same as Instant mail's: mail is delivered over
  the user's own connection to their mail server, with no server of
  ours to send push messages.
- **Store listing**:
  - App icon (512 × 512): `assets/icon/png/512.png`.
  - Feature graphic (1024 × 500): `packaging/android/play/feature-graphic.png`,
    rendered from `feature-graphic.svg` next to it (IBM Plex Sans from
    `app/assets/fonts`).
  - Phone screenshots: `packaging/android/play/screenshots/` (824 × 1464,
    16:9). Play takes at most 2:1, so the README's 390 × 844 phone
    screens (2.16:1) are refused. Render them again with
    `cd app && SCREEN_PHONE=play SCREEN_OUT=<dir> flutter test screenshots/screens_test.dart`.
  - Name, short and full description: `packaging/android/play/listing.md`.
- **Testers**: a closed test needs a list of testers (email addresses or
  a Google group); new personal developer accounts must run a closed
  test with enough testers for the required time before production
  (the Dashboard shows what is still needed).
- **Before each upload**: the `.aab` from a release built after the
  client ID variables were set (sign-in buttons work without asking for a
  client ID), a higher version code than the last upload, and
  `check-play-bundle.sh` passing (CI runs it). Every native library in
  the bundle is aligned for 16 KB memory pages (NDK 28), as Play
  requires for apps targeting Android 15 and later.

## Linux

The `.deb` installs to `/opt/citusmail`, with `/usr/bin/citusmail`, a desktop
entry, icons and AppStream metadata. It needs GTK 3 and libsecret, and a
keychain (GNOME Keyring or KWallet).

The Flatpak is built from the release bundle on the
`org.freedesktop.Platform` 25.08 runtime (nothing is compiled inside). Its
sandbox allows only:

| Permission | Why |
| --- | --- |
| `--share=network` | your own mail servers |
| `--socket=wayland`, `--socket=fallback-x11`, `--device=dri`, `--share=ipc` | the window |
| `--talk-name=org.freedesktop.secrets` | passwords in the system keychain |
| `--talk-name=org.freedesktop.Notifications` | new-mail notifications |
| `--filesystem=xdg-download` | saving attachments to Downloads |

No access to your home folder; the file picker and links use portals.

```bash
flatpak install --user citusmail-0.1.0.flatpak
```

## Windows

Inno Setup installs for the current user (no administrator rights) into
`%LOCALAPPDATA%\Programs\Citusmail`. Its Start-menu shortcut carries the app
identity Windows needs to show notifications. The installer is **not
code-signed** (that needs a paid certificate), so SmartScreen shows
"unknown publisher". Uninstalling keeps local data and keychain entries.

**Microsoft Store**: CI also packs an MSIX, `citusmail-<version>.msix`,
and after each release submits it to the Store ("Publish to Microsoft
Store"). Setup (Partner Center, the `MSSTORE_*` secrets)
and the first submission by hand: [docs/microsoft-store.md](../docs/microsoft-store.md).
