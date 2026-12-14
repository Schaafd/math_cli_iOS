# Math Zen for iPhone and iPad

Look for **Math Zen Calculator** in TestFlight and **Math Zen** on your Home Screen. Updating from Math CLI keeps your notebooks, trial and lifetime purchase.

Start on the keypad, type an expression or use the same 307 named commands as [Math Zen in the terminal](https://github.com/Schaafd/math_cli/tree/3c016f08d32edd60b064e7e5c36b5d957bc0311b). Every entry goes through the same native Swift evaluator. History, variables, the previous answer and custom functions belong to the current notebook.

## Try it

Tap the keyboard beside the readout. Enter these lines one at a time.

~~~text
radius = 12
pi * radius^2
ans / 4
add 2 3 | multiply 4
plot sin -6 6
~~~

Tap a result to copy it, edit the calculation, bookmark it, name a variable or save a reusable formula. Variables can stay in the current notebook or be shared across notebooks on the device. Tap a graph to inspect individual measurements, move through saved samples or export them as CSV. The sine curve on a blank notebook runs a real example.

**Library** contains searchable commands, memory and guided recipes. Hold Library for shortcuts. Tap the notebook name to switch projects or move work to another device.

## Scientific and graphing calculators

Tap **ƒx**. Tap the layer name to advance one set of keys, tap the down arrow for the full list, or swipe the keys sideways. The eight layers include inverse functions, powers and roots, hyperbolic functions, statistics, counting, constants and notebook memory. Toggle DEG to enter a degree conversion that also works in the terminal.

Open **Graph** beside the notebook name. Plot `a*sin(x)+b`, move the sliders, add `x^2-1` and choose **Analyze**. Trace a point, examine intersections and slopes, or inspect a table and export CSV. Each notebook remembers its graph. [Walk through the graph tools](Docs/IOS_APP_GUIDE.md#graph-equations).

On an iPhone Duo, leave the layout on **Automatic** and unfold for a full-width calculator. Tap **Graph** to slide the calculator to the right. Open the graph on the cover first and the two instruments snap into place when you unfold. Expand the graph to give it the entire screen or close it to return to the wide keypad.

## Siri, Spotlight and the Mac

Say “Calculate with Math Zen” and try “15 times 8”. Search Spotlight for **Graphing calculator** or a command such as **Mean**. Five App Shortcuts support calculations, lookup, formatting and opening the instruments. Only the built-in catalog and the two instruments are indexed.

The [local Mac companion](Tools/Mac/README.md) brings these actions to macOS and can calculate or typeset selected text through Services. For a local MCP client, use [the terminal package](https://github.com/Schaafd/math_cli/blob/3c016f08d32edd60b064e7e5c36b5d957bc0311b/docs/local-mcp.md) and run `math mcp config --full-access`. Use this only with trusted clients. It includes notebook and file operations. Omit the flag for a scratchpad.

## Pick up on another device

On a Mac with iCloud Drive, check the signed-in account with `math sync login` and run `math sync on`. Tap the notebook name on iPhone or iPad, open **iCloud Drive → Sign in with Apple → Choose iCloud Drive folder** and select **iCloud Drive → Math Zen**. Sign-in is required only for sync. Use the same iCloud Drive account on both devices. If you already sync, keep the folder shown by `math sync status`. This connects all notebooks and their history, including deletions. Only use a private folder. See [setup, privacy and conflicts](Docs/IOS_APP_GUIDE.md#sync-over-icloud-drive).

## Share a calculation

Tap a result → **Format & share**, or open **History → Share history** to choose rows in order. Pick a coffee-stained napkin, a shop receipt, green-bar printer paper or a blueprint. Send the visible page as PNG or the entire selection as PDF. Choose **Text** for original syntax, plain-text formatting, TeX or Markdown.

For display math, enter `(1+sqrt(5))/2` and tap the superscript icon by the readout or **LaTeX** on a wide display. Choose **Ivory**, **Midnight** or **Clear**. Copy the math, share a transparent PNG, export a vector PDF or open **LaTeX source** for an editable `.tex` document. Hide results to make a worksheet. [Try the examples](Docs/IOS_APP_GUIDE.md#make-a-latex-page).

## Manually transfer a copy

1. Type `export_session bridge.json` in the terminal or start with [a sample session](MathCLITests/Fixtures/Bridge.json). Move the JSON file to Files on the phone.
2. Tap the notebook name, choose **Import notebook** and select the file. Import creates a separate notebook. It never replays saved commands.
3. Continue calculating, then choose **Export current notebook → Terminal session · JSON**. Move that file back and run `import_session bridge.json` in the terminal.

This is an explicit file transfer. Use **Notebook archive · JSON** for an iPhone backup that also keeps drafts and graph data. To share a named value across all your notebooks, use `persist`. To include shared values in a file, choose **Terminal with shared values · JSON**. See [Compatibility and limits](Docs/PARITY.md) for the differences between native Swift calculations and Python's scientific libraries.

## Free and Pro

| Feature | Free | Pro |
| --- | --- | --- |
| All commands, scientific keys, scripts, imports, exports and Duo layouts | Included | Included |
| Graph workspace | Two Cartesian curves, analysis, tables and sharing | Six curves, including polar and parametric |
| Notebooks, history, bookmarks, variables and custom functions | Included | Included |
| iCloud Drive sync, LaTeX exports, equation formatting and all four paper styles | Included | Included |
| Guided calculators | Everyday, 3 formulas | All 4 packs, 13 formulas |
| Personal recipes | 3 | Unlimited |
| Themes | 8 | 11 |

Choose an optional seven-day Pro trial or a one-time purchase. The trial ends without an automatic charge. Restore on other devices using the same App Store account. [Read the tier decision and release checklist](Docs/PRO.md).

## Build

Open `MathCLI.xcodeproj` and run the **MathCLI** scheme. The app targets iOS and iPadOS 17.6 or later. The CI workflow uses Xcode 27.2 and the latest installed iOS 27.2 simulator patch. The fold-aware layout uses the current [iPhone Duo layout APIs](https://developer.apple.com/videos/play/tech-talks/111463/) when available. An ordinary phone needs no device-specific configuration.

~~~bash
xcodebuild test -project MathCLI.xcodeproj -scheme MathCLI \
  -destination 'platform=iOS Simulator,name=iPhone 17e,OS=27.2' \
  -parallel-testing-enabled NO
~~~

On a Mac with Swift and the command line tools, `swift run mathcli-tool '7 + 9 * 2'` exercises the iPhone engine without a simulator. The Python CLI remains a separate project.

## Guides

[App guide](Docs/IOS_APP_GUIDE.md) · [Quick reference](Docs/QUICK_REFERENCE.md) · [Command catalog](Docs/COMMANDS.md) · [Parity](Docs/PARITY.md) · [Free and Pro](Docs/PRO.md) · [Development and tests](Docs/DEVELOPMENT_WORKFLOW.md)

[Internal TestFlight builds](Docs/TESTFLIGHT.md)
