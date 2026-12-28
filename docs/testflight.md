# TestFlight

Entertainment Value ships to TestFlight the same way as Halation: one Xcode Cloud workflow, **Daily TestFlight**, builds `main` and uploads it to app `Entertainment Value` (App Store Connect app `6853148579`) under the Tinkertanker team.

| Setting | Value |
|---|---|
| Team | Tinkertanker `PQ6U5ESLN2`, automatic signing |
| Bundle ID | `com.tinkertanker.entertainment-value` (tests use `.tests` and `.uitests`) |
| Source | `main` of `yjsoon/entertainment-value` |
| Start | Daily at 03:00 Asia/Singapore, plus manual start on `main` |
| Action | Archive `EntertainmentValue` (`EntertainmentValue.xcodeproj`) for any iOS device, clean build |
| Xcode | Xcode 26.6. Xcode 27 does not compile the app yet: it rejects `PetalShape`'s `Shape` conformance in `UI/Flower.swift`. Apple has said uploads need the iOS 27 SDK from April 2027, so that needs fixing before then |
| Distribution | `APP_STORE_ELIGIBLE` (TestFlight and App Store), so builds can reach external testers. Nothing submits them for App Store review or release |
| Internal testers | `EVal Internal`, which has access to all builds and gets each one once it has processed |
| External testers | `EVal Public`, joined through its public link. Apple only allows the link once a build is in TestFlight, so the script turns it on in a later run. A **TestFlight External Testing** post-action adds each build to the group and submits it for Beta App Review |
| Export compliance | `ITSAppUsesNonExemptEncryption` is `false` in `EntertainmentValue/Resources/Info.plist`, so builds need no encryption answer |
| Search keys | [`ci_scripts/ci_post_clone.sh`](../ci_scripts/ci_post_clone.sh) writes `Configuration/Secrets.xcconfig.local` from the workflow's secret environment variables `TMDB_READ_ACCESS_TOKEN` and `RAWG_API_KEY`. Without them, film, TV and game search need a key entered in Settings. The keys end up readable inside the app, so use keys that can be revoked |

## Build numbers

`MARKETING_VERSION` (now 0.1.0) is the version testers see; change it in the project when YJ asks for a new one. Xcode Cloud ignores `CURRENT_PROJECT_VERSION` and numbers builds itself, so the project's value stays at 1. Its counter is under **Apps > Entertainment Value > Xcode Cloud > Settings > Build Number**. If a build is ever uploaded another way, set **Next Build Number** above it there first, or the next Xcode Cloud upload will be rejected.

The first build of each `MARKETING_VERSION` gets a full Beta App Review before external testers see it, which can take a day or more. Later builds of the same version are usually approved much faster. Internal testers get every build without review.

## The setup script

[`scripts/xcode-cloud-workflow.ts`](../scripts/xcode-cloud-workflow.ts) creates or updates, through the App Store Connect API, the workflow, both groups, the `en-GB` beta description and the Beta App Review notes. It finds the app by its bundle ID. Without `--apply` it only reads and prints the current state, including the public link and the newest build's external state:

```sh
ASC_KEY_ID=... ASC_ISSUER_ID=... ASC_PRIVATE_KEY_PATH=/path/AuthKey.p8 \
  BETA_FEEDBACK_EMAIL=... BETA_PRIVACY_POLICY_URL=... \
  BETA_CONTACT_FIRST_NAME=... BETA_CONTACT_LAST_NAME=... BETA_CONTACT_EMAIL=... BETA_CONTACT_PHONE=... \
  bun scripts/xcode-cloud-workflow.ts [--apply] [--submit]
```

The `BETA_*` values are the owner's feedback address and Beta App Review contact. They stay out of the repository; when one is unset, the script keeps what App Store Connect already has, and lists any that Beta App Review still needs. `--submit --apply` adds the newest build to `EVal Public` and submits it for Beta App Review when it is ready; `--submit` alone only says what it would do. Use it for a build that missed the post-action.

The API does not expose Xcode Cloud post-actions or environment variables, so the script only writes the workflow when one of its own fields differs. Whether a rewrite keeps them is untested, so after any run that writes the workflow, check the post-action and both secret variables are still there. It needs a Tinkertanker key with Admin or App Manager access.

## One-time owner setup

The App Store Connect API cannot create an app record, an Xcode Cloud product or repository access, so these steps need YJ. The bundle ID is already registered.

1. Merge this setup to `main`. The workflow builds `main`, and Xcode reads the bundle ID from the project it has open.
2. The app record exists: `Entertainment Value`, app `6853148579`, English (U.K.), SKU `entertainment-value`, full access.
3. In Xcode 26.6 or newer, open `EntertainmentValue.xcodeproj` from `main`, choose **Integrate > Create Workflow…**, select the `EntertainmentValue` app with team Tinkertanker, and grant Xcode Cloud access to `yjsoon/entertainment-value` when asked. On GitHub, add it to the Xcode Cloud app's selected repositories and keep `yjsoon/halation` there. Finish with **Close**, not **Start First Build**, then disable the **Default** workflow Xcode created, because it builds on every push.
4. Run `bun scripts/xcode-cloud-workflow.ts --apply` with a Tinkertanker key and the `BETA_*` values. It stops with `blocked:` until step 3 is done. It creates `EVal Public`, and creates `EVal Internal` unless the app already has an internal group with access to all builds, which it reuses and names in its output. Don't create the groups by hand: an internal group made without access to all builds stops the script. This turns on the daily build at 03:00, so run it only when the app is ready for testers, and do step 5 straight after.
5. In App Store Connect (**Xcode Cloud > Manage Workflows**), edit **Daily TestFlight**: add the secret environment variables `TMDB_READ_ACCESS_TOKEN` and `RAWG_API_KEY`, and under **Post-Actions** add **TestFlight External Testing** with the group `EVal Public`.
6. Add internal testers, starting with YJ, to the internal group the script names (`EVal Internal` unless it reused another).
7. Once the first build is in TestFlight, run the script with `--apply` again to turn on the public link.

The TestFlight app is a different app from any copy installed from Xcode under the old bundle ID `com.yjsoon.whatfun`. It starts empty, and the old copy keeps its own data, so keep the old one until its data has been moved across.

## Agent boundaries

Agents may run the script without `--apply` to inspect state. Applying it, `--submit`, starting builds, changing testers or groups, and changing the beta description or review notes need an explicit request. Submitting for App Store review or release is never part of this workflow.

Signed archives on a Mac satellite cannot use a new development certificate, because the team is at Apple's limit. Archive with `CODE_SIGNING_ALLOWED=NO` and Xcode 26.6, then export with method `app-store-connect`, automatic signing, `-allowProvisioningUpdates` and the API key: Xcode signs the export with a cloud-managed Apple Distribution certificate. The app has no entitlements file, so nothing is lost by archiving unsigned.
