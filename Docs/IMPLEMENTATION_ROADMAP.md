# Release checklist

The [original development plan](https://github.com/Schaafd/math_cli_iOS/blob/f44acc453bc0e5de3a8670f99d0afe18ac8b8b47/Docs/IMPLEMENTATION_ROADMAP.md) records the early prototype. Its operation counts, setup steps and timelines predate the native engine. Use the checks below for a release decision.

## Automated evidence

| Area | Acceptance |
| --- | --- |
| Build | A generic Release device build succeeds. App icon, catalog and privacy manifest are present. The local purchase fixture is absent. |
| Calculation | Catalog matches the pinned revision, all examples run, reference workflows pass and the generated comparison reports no differences. |
| Continuity | The Python → Swift → Python round trip succeeds. The migration suite can open a previous on-disk store. Damaged imports do not overwrite existing notebooks. |
| Layout | Phone, Duo and tablet UI workflows succeed. The compact, wide, book and tabletop samples remain readable. Drafts survive preferences and notebook changes. |
| Pro | Free formulas work without a purchase. Gate tests cover limits, restoration and revocation. Local StoreKit tests require a verified transaction. |

Use the [Actions runs](https://github.com/Schaafd/math_cli_iOS/actions/workflows/ios.yml) for the commit being evaluated. A green run applies to its recorded SDK, simulator versions and devices.

## Before distribution

1. On a signed build, test the current public OS patch and a device close to the minimum supported release. Check cold launch, app recovery after memory pressure, hardware keyboard, touch and haptics.
2. On iPhone Duo, exercise open, closed and partially open postures with the keyboard visible. Review the [Duo checklist](DEVELOPMENT_WORKFLOW.md#verify-iphone-duo).
3. Run VoiceOver and Switch Control through calculation, error recovery, a chart, imports and restoring a purchase. Check Reduce Motion, increased contrast, large text and non-English number entry.
4. Use the Files picker to exchange a named terminal session with a phone. Verify that an older installation upgrades with existing bookmarks and variables intact.
5. Validate the actual product in sandbox and TestFlight using the [Pro checklist](PRO.md#before-selling-pro). Confirm metadata, localizations, privacy information and distribution signing.

## Further work

Keep the reference checkout and generated tests in sync as the terminal evolves. Broader symbolic algebra, very large datasets, live synchronization and external plugins are separate product and engineering decisions. See [compatibility](PARITY.md) before expanding a support claim.
