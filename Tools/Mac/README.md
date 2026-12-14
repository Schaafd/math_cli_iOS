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
- Click the function layer name to advance. The arrow opens a list of all eight layers. Enter `(1+sqrt(5))/2` and press ⇧⌘E or click **LaTeX**. Copy the math or save a PNG, PDF or editable TeX document. Uncheck **Include result** to make a question without an answer.
- Select editable plain text such as `sqrt(144)` in an app that supports Services. Choose **Services → Calculate with Math Zen** to replace it with `12`. Use **Format Equation with Math Zen** to typeset an equation without evaluating it. Services only see the selection sent by the calling app.
- Open the app once. Search for **Graphing calculator** or **Mean** in Spotlight. Look for Math Zen in Shortcuts. Try “Calculate with Math Zen” with Siri. The system controls indexing and discovery. No calculation, notebook or history is added to the index.
- For persistent work install [Math Zen in the terminal](https://github.com/Schaafd/math_cli/tree/630341df75855cb9b0b036cb637d92b2251d4f7c). Check iCloud with `math sync login`, then opt in with `math sync on`. To create a local MCP client configuration use `math mcp config` or, for a trusted client with notebook and file access, `math mcp config --full-access`.

## Typeset from the terminal

Install the signed local companion as `Math Zen.app` in `~/Applications` or `/Applications`. With Math Zen CLI 0.5 or later, try these in a directory where the new files can be created.

~~~bash
math share ivory --equation '(1+sqrt(5))/2' ratio.pdf
math share clear --equation '\int_0^\pi \sin(x)\,dx=2' integral.png
math share midnight history --hide-results worksheet.pdf
math share ivory bookmarks selected.tex
~~~

The terminal verifies the app signature, bundle identifier and renderer version, then passes only the selected expressions and included answers over standard input. The local app returns bytes. The terminal creates a new file and refuses to overwrite an existing one. Use PDF for a multipage selection. `math share latex` remains available for text on other platforms or without the app.
