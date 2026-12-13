# Math CLI for iPhone and iPad

Start on the keypad, type an expression or use the same 307 named commands as [Math CLI in the terminal](https://github.com/Schaafd/math_cli/tree/921731d57d9d0ff609a5fdd8433b989b0523397e). Every entry goes through the same native Swift evaluator. History, variables, the previous answer and custom functions belong to the current notebook.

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

## Pick up on another device

On a Mac with iCloud Drive, run `math sync on`. Tap the notebook name on iPhone or iPad, open **iCloud Drive → Choose iCloud Drive folder** and select **iCloud Drive → Math CLI**. This is optional. It connects all notebooks and their history, including deletions. Only use a private folder. See [setup, privacy and conflicts](Docs/IOS_APP_GUIDE.md#sync-over-icloud-drive).

## Share a calculation

Tap a result → **Format & share**, or open **History → Share history** to choose rows in order. Pick a coffee-stained napkin, a shop receipt, green-bar printer paper or a blueprint. Send the visible page as PNG or the entire selection as PDF. Choose **Text** for original syntax, typeset math, LaTeX or Markdown.

## Manually transfer a copy

1. Type `export_session bridge.json` in the terminal or start with [a sample session](MathCLITests/Fixtures/Bridge.json). Move the JSON file to Files on the phone.
2. Tap the notebook name, choose **Import notebook** and select the file. Import creates a separate notebook. It never replays saved commands.
3. Continue calculating, then choose **Export current notebook → Terminal session · JSON**. Move that file back and run `import_session bridge.json` in the terminal.

This is an explicit file transfer. Use **Notebook archive · JSON** for an iPhone backup that also keeps drafts and graph data. To share a named value across all your notebooks, use `persist`. To include shared values in a file, choose **Terminal with shared values · JSON**. See [Compatibility and limits](Docs/PARITY.md) for the differences between native Swift calculations and Python's scientific libraries.

## Free and Pro

| Feature | Free | Pro |
| --- | --- | --- |
| All commands, graphs, scripts, imports, exports and Duo layouts | Included | Included |
| Notebooks, history, bookmarks, variables and custom functions | Included | Included |
| iCloud Drive sync, equation formatting and all four paper styles | Included | Included |
| Guided calculators | Everyday, 3 formulas | All 4 packs, 13 formulas |
| Personal recipes | 3 | Unlimited |
| Themes | 8 | 11 |

Pro uses a one-time StoreKit purchase. The local configuration provides a test price. A live product and price require App Store Connect setup. [Read the tier decision and release checklist](Docs/PRO.md).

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
