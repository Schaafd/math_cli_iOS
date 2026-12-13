# Math CLI on macOS

This optional Mac app uses the same native Swift calculator, command catalog, scientific keys and graph engine as the iPhone. It provides a quick work area, five App Shortcuts, two Services and a local Spotlight catalog. Use the separate Python CLI for synced notebooks and the local MCP server. The Mac work area does not edit the CLI’s notebooks.

## Build a local copy

On macOS 15 or later with Xcode 27.2 installed, run this from the repository root.

~~~bash
bash Tools/Mac/build.sh
test ! -e "$HOME/Applications/Math CLI.app" || exit 1
ditto -x -k build/Quick/Math-CLI-Mac.zip "$HOME/Applications"
open "$HOME/Applications/Math CLI.app"
"$HOME/Applications/Math CLI.app/Contents/MacOS/Math CLI" --check-spotlight
~~~

The script uses Xcode’s App Intents metadata processor, validates the catalog and shortcuts, and signs the app locally with an ad hoc signature. Use this for local development only. It is not a notarized public distribution. Choose only one copy to register with macOS. The Spotlight check queries the system for each expected item ID and title. A Mac with indexing disabled cannot complete this check.

## Use it

- Press ⌘1 for the scientific calculator and number pad, ⌘2 for two live Cartesian curves and ⌘3 for commands.
- Select editable plain text such as `sqrt(144)` in an app that supports Services. Choose **Services → Calculate with Math CLI** to replace it with `12`. Use **Format Equation with Math CLI** to typeset an equation without evaluating it. Services only see the selection sent by the calling app.
- Open the app once. Search for **Graphing calculator** or **Mean** in Spotlight. Look for Math CLI in Shortcuts. Try “Calculate with Math CLI” with Siri. The system controls indexing and discovery. No calculation, notebook or history is added to the index.
- For persistent work install [Math CLI in the terminal](https://github.com/Schaafd/math_cli/tree/a8e0b378962ce1e5f05254a1ae847947c2486e49). Check iCloud with `math sync login`, then opt in with `math sync on`. To create a local MCP client configuration use `math mcp config` or, for a trusted client with notebook and file access, `math mcp config --full-access`.
