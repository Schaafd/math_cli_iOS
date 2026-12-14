# Math Zen Free and Pro

Keep the math portable. An expression from the terminal should run on a free phone, including when it came from a paid calculator template. Sell the convenience of advanced graphing, a curated form, a larger personal recipe library and additional finishes in a single permanent upgrade.

## What the purchase changes

| Capability | Free | Math Zen Pro |
| --- | --- | --- |
| Native commands and typed expressions | All 307 commands | Same |
| Scientific keys, plot commands, sample inspection and export | All | Same |
| Live graph workspace | Two Cartesian curves, trace, numerical analysis and tables | Six curves including polar and parametric |
| Siri, Shortcuts and Spotlight | All | Same |
| Notebooks, history, bookmarks, variables and functions | All, including shared values | Same |
| iCloud Drive, paper styles, LaTeX, image, PDF and formatted text sharing | All | Same |
| Files, scripts, accessibility and Duo | All | Same |
| Guided packs | Everyday | Everyday, Geometry, Data analysis and Motion |
| Guided calculators | Percentage change, share of a total and splitting evenly | Also 4 geometry, 3 analysis and 3 motion calculators |
| Personal recipes | Create up to 3 | No slot limit |
| Themes | Tide, Dark, Light, Ocean, Forest, Sunset, Synthwave and High Contrast | Also Graphite, Iris and Ochre |

Personal recipes are saved forms with numeric fields. A regular `def` function, a bookmarked expression, a saved variable and a notebook never use a recipe slot. The history limit is a storage preference available to everyone.

## Options considered

| Option | Trade-off |
| --- | --- |
| One non-consumable Pro upgrade | One purchase and one restore path. Users can see everything it includes before buying. This is the implemented model. |
| Sell each calculation pack separately | Useful for a large specialist catalog. With three small packs it adds product choices and makes restoration and upgrades harder to explain. |
| Charge for saved variables, history or exchange | Makes a terminal session unreliable after import and risks locking people away from their own work. Keep these free. |
| Themes alone | Simple to explain. Pairing them with time-saving tools gives Pro a practical benefit. |
| Subscription | The current product works locally. Revisit recurring pricing only if there is a continuing service people actually want. |

The US StoreKit fixture uses **$9.99 once** for lifetime access. The purchase screen always displays StoreKit’s localized `Product.displayPrice`. The price in App Store Connect controls the storefront. See [Apple’s StoreKit testing guide](https://developer.apple.com/documentation/storekit/testing-in-app-purchases-in-xcode).

## Seven days of full access

A separate $0 non-consumable named **7-day Trial** (`com.codingzen.MathCLI.pro.trial7`) follows [Apple’s non-subscription trial guidance](https://developer.apple.com/app-store/review/guidelines/#in-app-purchase). Both products must load and the trial must be free before the start button appears. Users may dismiss the offer, work offline and return from Settings. Neither the first launch nor signing in to sync starts the trial.

A verified redemption unlocks Pro for 168 hours from the original purchase date. The app rechecks while open, on foreground entry and when purchases change. An existing lifetime purchase wins. Expiration never initiates a purchase. Previously saved recipes, graph definitions, history and free tools remain available. Premium curves stay saved and can be copied or removed. Editing and plotting them require Pro.

On a second iPhone or iPad, use the same App Store account and **Restore Purchases**. Restoration keeps the original end date. Signing out of sync doesn’t revoke purchases. Sign in with Apple authorizes sync only. Never copy a paid flag or receipt into a notebook. The Mac companion and Python CLI have no paid gates.

## What enforces access

[ProStore](../MathCLI/Features/Settings/ProStore.swift) owns the lifetime product ID `com.codingzen.MathCLI.pro` and the trial ID above. It asks StoreKit for both non-consumables and checks verified [current entitlements](https://developer.apple.com/documentation/storekit/transaction/currententitlements) at launch and on foreground entry. A [transaction listener](https://developer.apple.com/documentation/storekit/transaction/updates) observes grants and revocations. Direct purchases require a verified, matching, unrevoked transaction before unlocking. Only an explicit **Restore Purchases** calls [AppStore.sync](https://developer.apple.com/documentation/storekit/appstore/sync%28%29).

The same `FeatureAccess` policy applies to controls and actions.

- A locked theme opens the comparison page. The effective theme is checked again when rendered, even if preferences were changed elsewhere.
- A paid pack checks access when opened and again when its formula is applied.
- `RecipeBook.save` enforces the creation limit regardless of which screen opened the editor.
- If the purchase is refunded, the app falls back to the free palette and disables new Pro actions. All existing personal formulas remain usable, editable and removable, even above the free limit.
- Canceling, waiting for approval or failing verification never grants access. If pricing cannot load, the comparison page offers retry and restore. Free calculations work offline.

There is no unlock flag in preferences or exported files. This is a local StoreKit entitlement check for local features. It does not provide a server-side identity or an authorization mechanism for a future cloud service.

## Before selling Pro

1. Confirm the app record and bundle ID `com.codingzen.MathCLI`. Verify both non-consumables, free and paid prices, territories, localized metadata and review materials in App Store Connect. Decide separately on Family Sharing.
2. Run the local test suite using [the fixture](../MathCLI/Resources/MathCLI.storekit). Inspect the free and paid layouts. Check cancellation, delayed approval, restoration, refunds and behavior offline. The release build check rejects a bundled local fixture.
3. Disable the local StoreKit configuration for a real sandbox scheme. In a signed build, use an eligible sandbox account without Pro to check the trial. Use [Apple’s sandbox](https://developer.apple.com/documentation/storekit/testing-in-app-purchases-with-sandbox) to verify the actual listing, localized prices, purchase sheet, relaunch, reinstall, restore on another device and revocation. TestFlight and sandbox verification are separate from local simulator tests.
4. For review, point to **Settings → Compare Free and Pro** and **Library → Recipes**. Review the privacy declaration, app availability, purchase agreements and support information before submitting.

This repository contains no App Store Connect credentials. Building or pushing it does not create products, change storefront prices or submit an app.
