# Development and verification

Open `MathCLI.xcodeproj`. Select the shared **MathCLI** scheme and an iPhone, iPhone Duo or iPad simulator. The iOS and native Mac projects resolve [SwiftMath 1.8.0](https://github.com/mgriebling/SwiftMath/tree/cd11ac420d1f064cea4b76378c82a9733d830da0) with Swift Package Manager. Both reference the same revision and include the license and Latin Modern math font resources. Xcode needs the package at build time. Rendering works offline without Python, a web view or a TeX installation. The root Swift package is an optional Mac harness for the native engine.

## Run a calculation without a simulator

On macOS with Swift 6.2 or later, run the following from this repository.

~~~sh
swift run mathcli-tool '7 + 9 * 2'
swift run mathcli-tool 'add 7 2 | multiply 4'
~~~

The tool shares the iPhone’s Swift sources. It does not test SwiftUI, SwiftData, StoreKit, device postures or the iOS sandbox.

## Compare with the terminal

Use a trusted checkout of [Math Zen](https://github.com/Schaafd/math_cli). The reference commit is stored in [Terminal.json](../MathCLITests/Fixtures/Terminal.json). These commands create a separate checkout in a temporary directory. Avoid reusing a terminal checkout with uncommitted work.

~~~sh
work=$(mktemp -d)
terminal="$work/terminal"
ref=$(python3 -c 'import json; print(json.load(open("MathCLITests/Fixtures/Terminal.json"))["source"])')
git clone --no-checkout https://github.com/Schaafd/math_cli.git "$terminal"
git -C "$terminal" checkout --detach "$ref"
python3.13 -m venv "$work/env"
"$work/env/bin/python" -m pip install -e "$terminal[all]"
"$work/env/bin/python" Tools/check_exchange.py "$terminal"
~~~

The check runs the Python command engine, compiles the same Swift sources as the app with optimizations, verifies a session in both directions, compares full search rankings and checks generated cases. The `MATHCLI_PROBE` compilation condition isolates defaults in a temporary suite. Only the test probe defines it. `numeric_parity.py`, `table_parity.py` and `workflow_parity.py` exercise the catalog in a temporary directory. A new command needs both a reference example and coverage in the [behavioral comparisons](PARITY.md). The exchange test also reloads the data records used by SwiftData. A separate benchmark measures 50 answer updates in the standalone defaults backend, both with and without a 256 × 256 matrix. The plot benchmark evaluates a parsed trigonometric expression at 2,410 points and checks the sum against the corresponding identity. These timings exclude SwiftData writes and the UI. They are informational and depend on the host.

To refresh the reference intentionally, run `Tools/refresh_parity.py` with the same interpreter and the path to the new trusted CLI revision. Review all changes to [Commands.json](../MathCLI/Resources/Commands.json), [Terminal.json](../MathCLITests/Fixtures/Terminal.json), [Bridge.json](../MathCLITests/Fixtures/Bridge.json) and [the command guide](COMMANDS.md). Implement the corresponding behavior and rerun both suites. Expected answers belong in the tests. The app bundle only needs names, categories, help, usage and examples.

## Build and test the app

The [iOS workflow](../.github/workflows/ios.yml) selects Xcode 27.2 and the newest installed patch of its iOS 27.2 simulator runtime. See [Apple’s Xcode support matrix](https://developer.apple.com/support/xcode/) for SDK and host requirements.

~~~sh
xcodebuild -version
xcrun simctl list devices available
xcodebuild build -project MathCLI.xcodeproj -scheme MathCLI \
  -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO

xcodebuild test -project MathCLI.xcodeproj -scheme MathCLI \
  -destination 'platform=iOS Simulator,name=iPhone 17e,OS=27.2' \
  -parallel-testing-enabled NO
~~~

Repeat with `iPhone Duo` and `iPad Pro 11-inch (M5)`. Use the exact installed OS or destination identifier from `simctl`. To isolate a suite, add `-only-testing:MathCLITests` or `-only-testing:MathCLIUITests`.

- **Release** compiles a generic device build without developer credentials. It checks the privacy manifest and simulator exclusions, verifies the compiled actions and phrase templates, and applies a temporary ad hoc signature with the Sign in with Apple request. The local StoreKit fixture must be absent. Check the signed entitlements again in App Store Connect after uploading a beta.
- **Mac** builds the [local companion](../Tools/Mac/README.md) and validates its compiled actions, shortcuts, calculator keys, Services and command resources. It also runs the command-line renderer against a fraction, a transparent image and a multipage selection. This artifact is for local use.
- **Parity** regenerates the catalog and checks for drift, then runs the two-way exchange and checks all 307 commands across the comparison suites. The local MCP check uses the installed terminal package and its stdio client in a separate temporary home. It never connects to a personal iCloud folder.
- **Simulator** uses two independent jobs per device. The workspace job runs unit tests, launch and result accessibility audits, workspace flows and the Duo pose test where supported. The commands job runs the editor, Library, Memory, notebook and recipe workflows on a freshly booted simulator. Attachments named `layouts-…` contain hosted views and unit results. Attachments named `screenshots-workspace-…` and `screenshots-commands-…` contain full simulator captures and UI results. Review both sets for each device. XCTest audits the keypad and result for hit regions, element descriptions, clipping and contrast, including the launch screen at large text. Inspect the logs and then test VoiceOver focus order and Switch Control on hardware. Retention is seven days. Use only synthetic data in these tests. Each job rejects empty or skipped suites and results from a different device. The Duo job also requires the seven captures from the live folding test.
- **Return to terminal** downloads the layout artifacts and verifies each exported notebook in the pinned Python CLI. The test uses the same local-only JSON export as the notebook menu. It verifies that a shared test value stays out of that file and that the explicit command export includes it. To replay this check, extract all three trusted layout artifacts into separate subfolders of `$work/layouts` and run `"$work/env/bin/python" Tools/check_return.py "$terminal" "$work/layouts"`.

The app target uses explicit Xcode source membership. Test folders use synchronized groups. When adding engine sources, check the Xcode target, Swift package and command probe. Keep `ACCELERATE_NEW_LAPACK` consistent across all three.

## Verify equation exports

Run `DriveAndPaperTests` for parsing, grouping, full precision, raw math input, literal fallback, worksheet privacy, graph axes, page counts, file representations and actual fraction-bar pixels. The **workspace** UI tests produce the menu and captures 81–88 on each simulator. Compare a typed integral, a saved result, a curve and a history selection. Check for clipped roots, missing bars, stale results and a checkerboard baked into the image. For a second implementation check, compile a shared .tex example in a local TeX editor with external commands disabled.

## Verify iPhone Duo

The calculator reads [SwiftUI division regions](https://developer.apple.com/videos/play/tech-talks/111463/) on iOS 27.1 and newer. The layout resolver also works in compact windows and with no fold. Tests use actual calculator views with supplied regions for book and tabletop layouts, compact windows and a wide tablet. These samples exercise geometry and rendering, independently of the simulator’s active display.

The iPhone Duo UI test moves the simulator between closed, open, partially folded and rotated states while keeping one draft alive. It checks the horizontal size class, draft, reachable equals key, actual window rotation and final result. In book mode, the prompt and first key must lie on opposite sides of the center. In tabletop mode, they must lie above and below the center. The test also opens and closes the system keyboard in tabletop mode. It captures the active app window because the main screen can point at the dark outer panel. Keep the simulator unlocked with the app in front. Other destinations exclude this test. The UI test target alone uses [SimulatorHinge](https://gist.github.com/apptects/085207d48d163ac9c353aefee1cb6752/05d422a80cae0228fed50426b6de0a0f01698943) by apptects UG, adapted from [auto-mobile](https://github.com/kaeawc/auto-mobile) under the [Apache 2.0 license](ThirdParty/SimulatorHinge.swift.LICENSE). The test sends the [orientation control used by Device Hub](https://skarol.dev/posts/scripting-the-iphone-duo-simulator/) because the standard XCTest orientation setter can report success while the inner window remains unchanged. This simulator event interface is undocumented and may change with a new runtime. The release check rejects the helper in the device executable. The app itself uses public SwiftUI layout APIs.

The graph test selects Trace on the cover, unfolds to a live graph on the left, continues the draft on the right, expands and docks the graph, closes it and folds again. Check captures 70–76 alongside 31–36. With a physical phone, listen for one short click as the panes settle. Test sound and haptics independently, then enable Reduce Motion. Simulator screenshots cannot establish sound, haptic feel or the timing of a physical hinge.

The layer test switches to degrees and Powers, docks the graph, restores the full calculator and checks that cubing 3 returns 27. Inspect captures 77–79. That test alone asks the debug simulator to play the spring at 1/20 speed for `Duo.mp4`. A slow runner can still drop frames. The other tests run at normal speed, and the release build excludes the recording switch.

Use [Device Hub](https://developer.apple.com/documentation/xcode/interacting-with-your-app-in-device-hub) for a continuous posture check. Start closed. Type `add 7 2 | multiply 4`, partially open the device, rotate it, open it flat and close it again. Check caret position, keyboard visibility, selection and history. Run the expression and expect **36**. Repeat with the graph explorer, a numeric field, large text and a hardware keyboard. Confirm that a gesture or control never depends on touching the fold. Repeat on hardware before distribution.

## Verify the instruments and system actions

Open **Graph → Window → Trigonometric window**. A sine plot has five zeros including the endpoints at ±2π. Check the integral of `sqrt(x)` from 0 to 1, approximately 0.66666667. Check that a pole in `1/(x-1/3)` gives no reliable result from 0 to 1. The tests also exercise repeated roots, corners, small positive minima, numerical derivatives, inverse angle keys and the free/Pro graph boundary.

On a signed device open Math Zen once. Search in Spotlight, then run a calculation in Shortcuts. A command opens its reference without recording a calculation. Verify that no history text appears in search. Test sync first signed out, then with Sign in with Apple and a dedicated private folder. Disconnect or sign out and confirm that local work remains available. Tests inject credentials and use temporary folders. Real Apple Account and iCloud delivery checks require signed devices.

## Verify purchases and migration

Read [Free and Pro](PRO.md) for StoreKit setup. The unit host leaves its first StoreKit connection to the local test session. The headless StoreKit test asks `SKTestSession` to create a transaction, then requires an independently verified matching entitlement before exercising the purchase handler, restoration and refund. UI tests launch with temporary notebooks and isolated preferences. The migration test writes the previous model schema to a temporary SQLite store and reopens it with the new models. Another test stores a large matrix, a function and an answer, closes the container and verifies all three with a fresh container. On iOS, local values, the answer and functions are separate optional records in the notebook. Imports prepare the records before inserting any rows and save them with history in the same transaction. Missing fields fall back to the original per-notebook defaults, while an encoded empty record means explicitly cleared. Shared bindings remain app-wide. An unreadable record is preserved before replacement. Keep a copy of any real library before testing an upgrade on a device.
