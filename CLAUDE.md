# Larpnet iOS

## Versioning

`MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` in `project.yml` -- set in **both** targets (the app
and `LarpnetNotificationServiceExtension`; they must match) -- follow **one** version line that only
ever goes up, shared by internal TestFlight builds and App Store releases:

- Every merge to `dev` (the internal-testing track): bump the minor component of
  `MARKETING_VERSION` (e.g. 1.34 -> 1.35), so every internal build carries its own distinct
  version. Also bump `CURRENT_PROJECT_VERSION` by 1 to keep local builds distinct, but note that
  **Xcode Cloud assigns the build number itself** (its own running counter -- e.g. builds 42/43
  for version 1.34), so the build number App Store Connect/TestFlight shows never comes from
  `project.yml`; only the version does. Run `xcodegen generate` afterward to regenerate the
  gitignored `Larpnet.xcodeproj` with the new values.
- `test` (external TestFlight) and `main` (App Store) ship **whatever version `dev` is already
  at** -- never renumber for a promotion, and never compute "next minor past what's live on the
  App Store".
- Once a version is live on the App Store, Apple closes it: no more uploads with that version.
  The dev bump rule keeps dev past it; if a dev build is ever rejected for this, bump again.

Never decrease either number, and never reuse a version number that was already uploaded. This
rule exists because of 2026-10-14: a release was renumbered to "next past the live App Store
version" (1.5 -> 1.6 (8)) while `test` was already at 1.33 (35), and that number then got synced
back to `test`, so the line went backwards and reused old numbers. It was fixed by jumping both
branches to 1.34 (36).

**Server-side chat version gate:** friendica-larpnet's `larpnet_matrix_outdated_app_min_version()`
rejects chat login from iOS builds in the range [1.8, 1.31) -- old builds from before standard
encryption mode. Never number a build inside 1.8-1.30 again, or chat will refuse to log it in.

## Branches and releases

Three tracks, each releasing automatically when Xcode Cloud finishes an archive:

| Branch | Xcode Cloud workflow | Build goes to |
|---|---|---|
| `dev` | Larpnet \| Dev | TestFlight internal group |
| `test` | Larpnet \| Test | TestFlight external group (Beta App Review) |
| `main` | Larpnet \| Default | App Store review, released automatically after approval |

- Feature PRs target **`dev`**. Bump the version in the PR (see Versioning).
- `.github/workflows/promote.yml`: a green dev archive is merged into `test` automatically (if
  the release notes check passes). A green test archive opens or refreshes a `test -> main` PR.
  **Merging to main needs the user's OK.**
- `.github/workflows/appstore.yml` + `scripts/asc_submit.py`: a green main archive is submitted
  for App Store review (any older submission still waiting is cancelled and replaced). Manual
  run: Actions -> App Store -> Run workflow with the Xcode Cloud build number (dry run by default).
- Both workflows react to the `xcode-cloud/<workflow>/archive` commit statuses that
  `ci_scripts/ci_post_xcodebuild.sh` posts, and `status` workflows always run from `main`'s copy
  of the file. Changes to them only take effect once they reach main.
- **Release notes:** `TestFlight/WhatToTest.pl.txt` and `WhatToTest.en-US.txt` are the single
  source. Xcode Cloud attaches them to every TestFlight upload, and asc_submit.py copies them into
  the App Store "What's New". The first line must name the current version (`Co nowego w 1.72:` /
  `What's new in 1.72:`); `scripts/check-whatsnew.sh` enforces it. Update both files in the same PR
  that bumps the version, written for users, not as a commit log.

## Test account credentials

`.larpnet_testuser` at the repo root (gitignored, never commit it) holds login credentials for a
seeded test account, useful for manually exercising features that need a real logged-in session
(e.g. avatar upload, photo albums, moderation flows) without using the user's own account.
Two lines, no trailing newline: line 1 is the username, line 2 is the password.

`LarpnetUITests/TestServerSeedUITests.swift` is also gitignored -- it's a throwaway seed script
with 5 test accounts' passwords hardcoded in plaintext directly in the Swift source (confirmed
never committed to history; keep it that way). If a UI test genuinely needs credentials, follow
`ScreenshotVariantsUITests.swift`/`LoginFlowUITests.swift`'s pattern instead: read them from
`LARPNET_TEST_USERNAME`/`LARPNET_TEST_PASSWORD` environment variables, never hardcode them.

## Languages (English + Polish)

The app follows the phone's language: Polish phones get Polish, everything else English (the
source language). All UI text lives in `Larpnet/Resources/Localizable.xcstrings` (also bundled
into the notification extension, for its notification texts).

- A literal passed straight to `Text`/`Button`/`Label`/`Section`/`navigationTitle`/`TextField`
  is localized automatically. Text that travels as a `String` first -- view-model error messages,
  enum titles, helper functions, ternaries -- must be `String(localized: "...")`, or SwiftUI
  shows it verbatim in English.
- Every new string needs its Polish translation in the catalog (match the Android app's
  wording in `larpnet-android/app/src/main/res/values/strings.xml`). Counts use plural
  variations (`one`/`few`/`many`/`other` in Polish); never build plurals with `count == 1 ? "" : "s"`.
- To check: build, then launch with `-AppleLanguages "(pl)"` (e.g. `xcrun simctl launch <udid>
  pl.larpnet.ios -AppleLanguages "(pl)"`).
