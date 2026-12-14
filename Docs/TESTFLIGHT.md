# Internal TestFlight for Math Zen

The existing App Store Connect record is **Math Zen Calculator**. The app icon, Siri phrases and Mac Services use **Math Zen**. Keep the existing bundle ID, transaction IDs and sync file format when changing the name.

The promotion branch is `testflight/internal` in `Schaafd/math_cli_iOS`. Pushing to that branch starts a Release archive check. The [workflow](../.github/workflows/testflight.yml) waits for approval in the [testflight-internal environment](https://github.com/Schaafd/math_cli_iOS/settings/environments) before it can use Apple credentials. A build uploaded this way is internal only. It cannot be submitted to the App Store or shared with external testers.

## One-time setup

1. In [App Store Connect](https://appstoreconnect.apple.com/apps), check the team and the iOS app for bundle ID `com.codingzen.MathCLI`. Use the existing app if present. Verify that the signing team is `GBJSTNV436`. If the app is new, register the explicit identifier and create the app record before uploading. Check any pending agreements and the latest uploaded version.
2. Under Users and Access → Integrations → App Store Connect API, use a dedicated team key authorized to upload builds and use [cloud-managed distribution signing](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/). Confirm the scope before creating a key. Team keys can cover other apps on the account. Keep the original .p8 file in secure storage. Apple allows one download.
3. Verify that the GitHub environment requires the owner as a reviewer, disables administrator bypass and allows only the branch `testflight/internal`. Set these three **environment secrets** there. Do not set repository-wide secrets. Do not paste keys into chat, workflow inputs, shell history or Git.
   - `ASC_KEY_ID` is the ten-character key ID.
   - `ASC_ISSUER_ID` is the issuer UUID on the team keys page.
   - `ASC_PRIVATE_KEY` is the complete, unencoded multiline .p8 file including both PEM delimiters.

With a trusted local GitHub CLI, these commands prompt for the two IDs and read the key from a file outside the checkout. Replace the example path.

~~~sh
gh secret set ASC_KEY_ID --repo Schaafd/math_cli_iOS --env testflight-internal
gh secret set ASC_ISSUER_ID --repo Schaafd/math_cli_iOS --env testflight-internal
gh secret set ASC_PRIVATE_KEY --repo Schaafd/math_cli_iOS --env testflight-internal < /secure/path/AuthKey_XXXXXXXXXX.p8
gh secret list --repo Schaafd/math_cli_iOS --env testflight-internal
~~~

## Promote a tested change

After the iOS workflow passes on the development branch or main, merge that exact commit into the promotion branch. Preserve the deployment files. For example, from a clean checkout:

~~~sh
git fetch origin
git switch testflight/internal
git pull --ff-only
git merge --no-edit origin/agent/ios-calculator-workspace
git push origin testflight/internal
~~~

The promotion workflow checks the most recent 50 passing iOS push runs for an ancestor with identical source, tests, project and CI. Only documentation, ignore rules and TestFlight tooling may differ. It uses Xcode 27.2 to create a device archive without Apple credentials, checks the Math Zen product and display names, bundle ID, platform, privacy manifest, build number and simulator exclusions, and exercises the uploader with a mock. The archive step checks the five App Intents and their shortcut phrases. It applies a temporary ad hoc signature with the Sign in with Apple entitlement so Xcode receives that capability when exporting. Apple distribution signing replaces this signature. Nothing is published during verification.

1. Open [Actions](https://github.com/Schaafd/math_cli_iOS/actions), select **Internal TestFlight** and inspect the commit, deployment scripts and matching test run. Review all changes carefully because this repository is public. Approve only the current intended commit with **Review deployments**. Reject obsolete requests. To retry an expired or failed request use **Re-run all jobs** on the latest commit.
2. The approved job checks the branch tip and rebuilds on a fresh runner. Xcode uses the API key to provision, cloud sign and upload. The initial build number comes from the run number and attempt. Xcode may increase it during distribution. Check the final number in App Store Connect. No archive, signing key or distribution log is published as a workflow artifact.
3. Wait for Apple processing and answer any export compliance questions in App Store Connect. Check existing automatic group assignments before upload. For a personal beta, use an internal group with only your own App Store Connect user. Check that the processed build is internal only and that the main app bundle entitlements include `com.apple.developer.applesignin` with the value `["Default"]`. Verify the internal group has access, set the build’s What to Test text from [the release notes](TESTFLIGHT_NOTES.md), then install it in TestFlight. This workflow never creates tester groups or sends invitations itself.
4. Try calculation, notebook migration, file exchange and folding on hardware. The app works without a live Pro product. For purchase testing, configure [both non-consumables](PRO.md) in App Store Connect. Use an eligible sandbox account for the trial before testing the lifetime upgrade. Test Sign in with Apple separately in the iCloud Drive settings. Local calculations and purchases remain independent of sync sign-in.

If signing fails, check the team ID, agreements, API permissions, cloud signing access and the app record. A successful unsigned archive alone does not establish signing access. Revoke a compromised key in App Store Connect and replace it in the protected environment.

[Apple distribution guide](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases/) · [Internal testing](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/)
