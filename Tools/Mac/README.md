# Math Zen on macOS

This optional Mac app uses the same native Swift calculator, command catalog, scientific keys and graph engine as the iPhone. It provides a quick work area, five App Shortcuts, two Services and a local Spotlight catalog. Use the separate Python CLI for synced notebooks and the local MCP server. The Mac work area does not edit the CLI’s notebooks.

The native Mac companion is separate from the iPad app that TestFlight can offer on Macs with Apple silicon. The iPad app includes the StoreKit purchases and iCloud notebook picker. The local Mac companion provides Services and a quick workspace for the terminal.

## Build a local copy

On macOS 15 or later with Xcode 27.2 installed, run this from the repository root.

~~~bash
bash Tools/Mac/build.sh
test ! -e "$HOME/Applications/Math Zen.app" || exit 1
ditto -x -k build/Quick/Math-Zen-Mac.zip "$HOME/Applications"
open "$HOME/Applications/Math Zen.app"
"$HOME/Applications/Math Zen.app/Contents/MacOS/Math Zen" --check-spotlight
~~~

The script uses Xcode’s App Intents metadata processor, validates the catalog and shortcuts, and signs the app locally with an ad hoc signature. Use this for local development only. It is not a notarized public distribution. Choose only one copy to register with macOS. The Spotlight check queries the system for each expected item ID and title. A Mac with indexing disabled cannot complete this check.

## Use it

- Press ⌘1 for the scientific calculator and number pad, ⌘2 for two live Cartesian curves and ⌘3 for commands.
- Select editable plain text such as `sqrt(144)` in an app that supports Services. Choose **Services → Calculate with Math Zen** to replace it with `12`. Use **Format Equation with Math Zen** to typeset an equation without evaluating it. Services only see the selection sent by the calling app.
- Open the app once. Search for **Graphing calculator** or **Mean** in Spotlight. Look for Math Zen in Shortcuts. Try “Calculate with Math Zen” with Siri. The system controls indexing and discovery. No calculation, notebook or history is added to the index.
- For persistent work install [Math Zen in the terminal](https://github.com/Schaafd/math_cli/tree/a197e553309621f0c69ab714958933ed75c95e52). Check iCloud with `math sync login`, then opt in with `math sync on`. To create a local MCP client configuration use `math mcp config` or, for a trusted client with notebook and file access, `math mcp config --full-access`.
