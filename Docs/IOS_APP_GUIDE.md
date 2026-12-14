# Using Math Zen

## Start calculating

A new notebook opens on the keypad. Tap `7 + 9 × 2 =` to get **25**. Type `× 4 =` to keep going from that answer and get **100**. The expression above the result returns it to the editor. Tapping the result opens the full value and its actions. Short answers also have direct copy and bookmark buttons beside the keyboard.

| Control | What it does |
| --- | --- |
| Keyboard beside the readout | Switch between typing and tapping. Press Go or the arrow to run a command. |
| `ƒx` | Show scientific keys. Tap the name to cycle, the down arrow for a list, or swipe the keys sideways. |
| Graph icon | Plot and compare equations without changing the calculation in progress. |
| `()` | Open or close a group. On the keypad, equals can close a valid unfinished group. |
| `±` | Change the sign of the last operand, including an entire function or group. |
| `Ans` | Insert the previous answer. A new calculation keeps its full precision. |
| Delete | Remove the last digit or inserted function. On an empty prompt it recalls the latest command. |
| `AC` | Clear an unfinished expression. On an empty prompt it clears the display. History remains available. |
| The sine curve | Run a plot example. Tap the plotted curve again for the interactive chart. |
| History icon | Search the current notebook and view bookmarks. |
| Sliders icon | Adjust appearance, layout, rounding, haptics, history and purchase settings. |

Errors leave the expression in place. For example, enter `8 ÷ 0`, press equals, delete the zero and type `4`. The corrected result is **2**. Tap an error for the full message, editing or the command library. A failed calculation keeps the previous successful answer.

## Use scientific keys

Tap a layer’s name to move forward, including from **Mem** back to **1st**. Tap just the down arrow to jump straight to any of the eight layers. A checkmark shows the active one. Your draft and angle unit stay in place.

Choose **1st** for trig, logs, squares and percent, or **2nd** for inverse trig, reciprocal and factorial. The six more specialized layers are **Powers**, **Hyp**, **Stats**, **Count**, **Const** and **Mem**. Enter comma-separated inputs for functions with multiple arguments. Try **Stats → mean → 2 , 4 , 9 → =** for 5.

Switch **RAD** to **DEG** and enter **sin → 30 → =** for 0.5. The key writes `sin(to_radians(30))`, so an exported calculation still works in the terminal. Typed trig and graphs always use radians. The setting affects newly inserted keys only.

**MS** stores the current number. **M+** and **M−** add or subtract, **MR** inserts the stored number and **MC** clears it. The register is per notebook. It is separate from the named variables in **Library → Memory**.

## Graph equations

Tap the graph beside the notebook name. On a very narrow screen, open the menu beside it. The first graph starts with `sin(x)`. Tap the pencil to replace it with `a*sin(x)+b` and choose **Save**. Scroll the equation list and slide **a** and **b**. Use `$name` for saved values. **Add → Cartesian** creates a second curve. Try `x^2-1`. Tap an equation to select it or use its eye to hide it.

Drag to pan and pinch to zoom. **Trace** follows the selected curve. Use **Window** for exact bounds, including constants such as `2*pi`. **Analyze** looks for roots, extrema and intersections of Cartesian curves and estimates the slope or a definite integral. These are numerical estimates. Zoom into a region of interest to refine the search. **Table** supports a custom start and step and exports CSV. Share a graph image or choose **Graph options → Save curve to history** for a snapshot.

Pro and the trial allow up to six curves. For a five-petal flower, choose **Polar** and enter `3*cos(5*theta)`. Add **Parametric** with `3*cos(t)` and `3*sin(t)` over 0 to `2*pi`. Use **Equal axis scale** to make the circle round. Your notebook keeps the editable graph on this device. Native backups keep the draft, while Drive and terminal exchange carry the history.

## Use Siri and Spotlight

Launch Math Zen once, then try “Calculate with Math Zen” followed by “15 times 8”. The English dictation shortcuts also recognize phrases like “twelve point five percent of eighty”, “sine of thirty degrees”, “five factorial”, “three quarters of eighty”, “mean of 2, 4 and 9” and “convert 32 degrees Fahrenheit to Celsius”. You can mix digits and number words. Keep each request short (up to 256 UTF-8 bytes). Shortcuts and Mac Services use the same parser. Try “Open graphs in Math Zen”, “Open scientific calculator in Math Zen”, “Find a command in Math Zen” or “Format an equation with Math Zen”. Open **Settings → Siri, Shortcuts and Spotlight** and tap **Next example** to see how the calculator interprets each phrase. Make a shortcut that accepts text, formats it and passes the output to another app. Shortcuts can run from a Home Screen icon, a share sheet or a supported Action button.

Search Spotlight for **Graphing calculator**, **Scientific calculator** or a command such as **Mean**. Tap a command to open its reference directly. **Use example** puts the example in the calculator. Press equals to run it. Only the built-in catalog and these tools go into the local index. Quick calculations do not use your current answer, variables or files. Use the app for notebook work. If the system permits search indexing, **Refresh command index** rebuilds the entries and checks how many Spotlight can find.

## Try and restore Pro

Select **Start 7-day trial** from the welcome screen or the plan at the top of **Settings**. The current TestFlight products use the US storefront. The trial starts when Apple confirms the free purchase. You can continue free without signing in to sync. Check **Settings** for the end time. Nothing is charged automatically. Buy Pro once to keep full access. With the same App Store account, use **Restore Purchases** on another device. An active trial keeps its original end date. Existing lifetime owners already have every Pro tool.

## Type a command

Tap the keyboard icon to use the terminal language. Common operations show a preview as you type. A completed pipeline can show the value at each step without changing the notebook. Scripts, assignments, file changes and function definitions run only when submitted.

~~~text
7 + 9 * 2
sqrt(16) + sin(0)
sin(pi / 2)
add 7 2 | multiply 4 | subtract 6
radius = 12
pi * radius^2
multiply $radius 2
ans / 3
def double x = multiply $x 2
double 9
mean([2^2, 3!, 8])
gcd(48, 18, 24)
abs(3+4j)
~~~

Use `*` or `×` for multiplication, `/` or `÷` for division and `^` or `**` for powers. A pipe passes the previous stage into the next operation. Use `$` inside a command to specify the exact argument position. Angles are in radians. The scientific percent key divides the last operand by 100, so `1 ÷ 50%` returns **2**. Typed `17 % 5` computes a remainder.

The imaginary suffix is `j` when you type, paste or copy an expression. The readout uses `i`. For example, enter `3+4j`, then tap `× 2 =`. The display shows **6 + 8i**. Use `abs(ans)` for the magnitude, **10**. A parenthesized square root binds like a function call, so `√(9)!` is **6**, while `√9!` takes the square root of 9 factorial.

On iOS 18 and newer, tap in the expression to place the cursor or select text. The shortcut bar inserts symbols at the cursor. Tap `(` or `[` to wrap a selection in parentheses or brackets. Suggestions complete the command you’re editing and leave later pipeline steps intact.

On a hardware keyboard, Command-L toggles the prompt, Command-K opens Library, Command-Y opens History and Command-comma opens Settings.

## Find a command or reuse a formula

Open **Library**. The **Commands** page searches the catalog and filters by category. Try `circle area`, `unit conversion`, `average` or `√`. Use the name shown in the results when typing a command. A command page shows usage, an example and a pin button. **Use example** returns to the keypad for review. **Insert command** opens the keyboard for arguments. For a numeric expression or answer, choose **Continue calculation** or **Use previous answer** to feed the value into another command. The command page shows what will go into the editor before you choose it. Hold Library to reach pins, memory and recipes quickly.

**Save as variable** gives a number, list or matrix a name. Tap a result on the calculator or in History, choose **Save as variable**, enter a name such as `cost` and tap **Save**. Saving a result keeps its full precision. It leaves the current expression and answer alone. An existing name is never overwritten by this action.

**Memory** contains variables, functions and open tables. Tap a value to insert it, or hold to copy its value or its reference (for example, `$cost`). A globe marks a shared value. Variables stay in the current notebook unless you turn on **Use in all notebooks** or share one explicitly with `persist radius`. A local variable with the same name takes precedence over a shared value. Removing the local override with `unset radius` reveals the shared value.

To move a single function, open **Library → Memory** and tap the copy button beside the function. Paste the definition into a terminal or another notebook. For example, enter `def twice x = multiply $x 2` and then `twice 9` for **18**. Copying a definition leaves the current draft, other values and history on the device.

**Recipes** offers guided calculations and saved formulas. Choose **Everyday → Split evenly**, enter a total and number of people, then tap **Use calculation**. Use the plus and minus controls to compare group sizes. The diagram shows one person’s share and the preview shows the amount. Press equals to add it to the notebook. Create a recipe with a name and a formula such as `{width} * {height}`. Each distinct name in braces becomes a numeric input. Swipe a saved recipe to edit or delete it. [Free and Pro](PRO.md) explains which tools require a purchase.

## Work with a table

Choose **Library → Memory → Load example data**. The table is called `measures`. Enter any of these commands.

~~~text
data_info measures
groupby measures city sum
correlation_matrix measures spearman
plot_scatter measures units cost
plot_hist measures units 4
plot_heatmap measures
save_data measures results.csv
~~~

Use **Open CSV or JSON table** to load a file from another app. Tap its name in Memory to insert a summary command. Open a result to inspect rows, see additional rows, copy CSV or share a copy. Open tables live in memory until the app closes. Use `save_data` to keep the underlying data in Files. Notebook backups preserve the results already recorded in history.

## Work with a graph or a matrix

~~~text
plot 'x^2 - 4' -3 3
plot_line 1 4 2 6 3 8
plot_scatter [1,2,3,4] [5,7,9,11]
matrix 2 2 1 2 3 4 | set m
det $m
plot_heatmap [[1,2],[3,4]]
~~~

Tap a graph to inspect it. Touch or drag on the plot for a reading. **Explore graph** opens a full-screen view with a sample slider, previous and next buttons, arrow keys, copy and CSV export. **Inspect data** lists all samples. A fitted scatter plot includes its equation and R². Changing a variable later leaves the saved plot intact.

## Sync over iCloud Drive

1. Make a notebook archive first. On the Mac, run `math sync login` to check the system iCloud account. Enter `math sync on` to create **Math Zen** in iCloud Drive. Existing connections keep the folder shown by `math sync status`, which may still be named **Math CLI**. Existing terminal notebooks go into that folder. Allow iCloud Drive to finish transferring them.
2. Tap the notebook name on the calculator. Choose **iCloud Drive → Sign in with Apple → Choose iCloud Drive folder**, browse to **iCloud Drive → Math Zen** (or your existing folder) and confirm the folder. Use a private folder. Anyone with access can read and change its files.
3. Try `math --notebook Garden 'width = 12'` and `math --notebook Garden 'width * 2'` on the Mac. On iPhone, choose **Sync now**, open Garden, enter `ans + 1` and expect 25. After the change arrives, run `math sync now` and `math --notebook Garden 'ans + 1'` on the Mac for 26.

Only sync requires sign-in. Use the same private iCloud Drive account on both devices. Sign in with Apple stores an opaque Apple identifier in the device Keychain. No name or email is requested. The terminal checks the Mac’s existing iCloud identity. Reconnect older configurations explicitly. **Sign out and pause sync** disconnects the device and removes the login. Neither sign-out nor disconnect removes notebooks or changes StoreKit access.

Math Zen checks the folder on return, after edits and every 30 seconds while the app is active. An idle terminal can refresh with `/sync now`. A successful check means the local folder is up to date. iCloud may still be transferring files. Work offline and reconnect later. If a file needs downloading, open Files or Finder to check its status, then retry.

All connected notebooks include their calculations, results, bookmarks, previous answer, local variables and functions. Unfinished expressions, editable graphs, calculator memory, shared values, settings, recipes and purchases stay separate. A calculation can still include a private value. Two notebooks with the same name stay separate. Repeated calculations are preserved individually. Concurrent changes to different values merge. If both sides changed one value offline, a logical counter and then device identifier break the tie. Check the history before relying on that value.

Explicit deletions propagate. A change unseen by a device deleting a notebook can return as **Recovered notebook**. A missing file never requests deletion. Automatic pruning of previously synced history is disabled to protect other devices. Keep a backup. Use **Disconnect this device** and `math sync off` to stop syncing. Both leave local work and the Drive files in place. Reconnecting merges subsequent changes.

## Turn your work into a card

Tap a result → **Format & share**. Or open **History**, search or filter by bookmarks and choose **Share history**, **Share search results** or **Share bookmarks**. Tap the count to choose individual calculations. The preview follows calculation order and stays fixed while new work arrives. For an unfinished equation, leave it in the input and choose **History → Format draft equation**. Formatting never runs the draft.

- **Paper** previews a napkin, receipt, green-bar printer listing or blueprint. Switch off **Include results** for a worksheet. Tap the preview to inspect it full screen, then pinch or use the zoom controls. Choose **Image** for PNG, or **PDF** for a printable copy. On multiple pages, the arrows change the page. **This page** sends just that image and **Full PDF** sends all selected pages.
- **Text** can copy or send typeset math, original calculator syntax, LaTeX or Markdown. Typesetting changes notation and does no algebra. Use original syntax to paste a command back into a calculator.
- Only selected expressions and included answers are exported. Check their contents before sharing. Choose fewer rows or text for large outputs. On the Mac, try `math share napkin --equation 'pi * 12^2'`, `math share printer history tape.svg` or `math format latex 'sqrt(9) + x^2'`.

## Make a LaTeX page

Enter `(1+sqrt(5))/2` and tap the superscript icon beside the keyboard. While typing, look in the top bar. A wide calculator shows **LaTeX** by name. On a hardware keyboard, press ⇧⌘E. You can format a draft before you press equals. After you calculate, **Include results** gives you the choice of sharing the full answer or just the question.

Open **History → Share history → LaTeX** to make a page of work. Tap the count to choose the rows you want. Try **Ivory** for a handout, **Midnight** for a presentation or **Clear** for black ink over your own background. Tap the preview to zoom in. Only the preview shows a checkerboard. For graph definitions, use **Graph → … → Format equations in LaTeX**. Hidden curves stay private.

| Choose | What you get |
| --- | --- |
| **Image** or **Page** | A PNG of the visible page. Clear uses a transparent background and crops a single equation to fit. |
| **PDF** | All selected pages in one vector document. |
| **TeX** | The math fragment on your clipboard. For several rows, paste it inside a display math block in an editor with `amsmath`. |
| **LaTeX source → Share .tex file** | A complete editable document with the package declarations included. |

For a worksheet, try `miles_to_kilometers 10.00`, `det 2 2 1 1 2` and `prime_factors 84`. When you turn off **Include results**, the target unit stays on the page and the answer disappears. A matrix keeps its rows and columns. For `integrate_symbolic 6 2`, an arrow marks the particular antiderivative saved by the calculator. If the input uses named values, the page shows the names and the recorded result. You can keep working without changing an older calculation.

Try `derivative 'x^3 + 2*x' x`, `integrate 'x^2' 0 3` or `[[1,2],[3,4]]`. You can also paste math such as `\int_0^\pi \sin(x)\,dx=2` directly into the prompt and choose LaTeX without running it. Try `f′(x)=2x` or `f''(x)=2` for derivatives. The offline renderer supports common math notation, matrices, aligned equations and a limited set of LaTeX math commands. It never runs TeX files or scripts. If it shows a line as typed, check for an incomplete expression or unsupported syntax. Very large selections may need to be split into shorter documents.

## Move between notebooks and devices

Tap the notebook name at the top. Each notebook keeps its own draft, history, functions and previous answer. Use the row menu to rename, close, reopen or delete. Closing keeps the notebook. Deletion requires confirmation.

| File option | What it carries |
| --- | --- |
| Terminal session · JSON | Calculations, local variables, functions, answer and history in the Python CLI’s session format. |
| Terminal with shared values · JSON | Also include shared variables and legacy shared functions, when available. |
| Notebook archive · JSON | A native backup with calculator and graph drafts, calculator memory, bookmarks, typed results, charts and cleared-display position. |
| Readable notes · Markdown | A human-readable transcript. |
| Back up all notebooks | One native archive containing open and closed notebooks, including which one was selected. |

Use **Import notebook** for terminal sessions and native archives. Imported work receives a new identity and, if needed, a numbered name. Import never runs the saved commands. Use the terminal’s `export_session project.json` and `import_session project.json` to move a project in either direction. [Compatibility and limits](PARITY.md) covers typed file commands, shared values and transfer boundaries.

A script is different from a notebook. Put a trusted UTF-8 file named `budget.mathcli` in **On My iPhone → Math Zen** in Files, then enter `run budget.mathcli`. Use `run budget.mathcli true` to see each step. A nested `run` looks in the calling file’s folder. You can also enter a few steps directly, such as `eval 'price = 20; price * 1.08'`, which returns 21.6.

A script can read your notebook. Ordinary assignments inside it disappear when it finishes or stops on an error. An explicit `persist`, a function definition or a file write can survive it. Review a file before running it.

## Fit the screen

The sample of π under **Settings → Appearance** updates with your theme, number font, color and rounding. High Contrast keeps the readout white. Changing decimal places leaves the stored value unchanged.

Use `round 7.125 2` to change the value itself. The result is 7.12 because exact halfway cases round to the even digit. Like the terminal, the app rounds the underlying binary value. For example, `2.675` is stored just below the halfway point and `round 2.675 2` gives 2.67.

On supported systems, **Settings → Workspace → Liquid Glass controls** changes the material on floating controls. Reduce Transparency and High Contrast keep controls solid. Reduce Motion disables the interactive glass response.

With **Automatic**, unfold an iPhone Duo for a full-width scientific calculator. Tap **Graph** to slide the calculator to the right and dock the graph on the left. If you’re already tracing on the cover screen, unfold to see both instruments at once. The graph’s expand button gives it the whole screen. Tap the split icon to bring back the calculator, or close the graph to give the calculator the whole screen again. Your draft, graph bounds and inspection point stay with the open notebook.

The short click marks the end of docking. In **Settings → Calculator**, change **Graph snap sound** and **Haptic feedback** independently. Reduce Motion switches layouts immediately.

**Settings → Workspace → Layout** has three choices. Automatic adapts to available space. Duo prefers a left display and a right keypad when there is room. Stacked puts the keypad below the work where height permits. On a partially open iPhone Duo a reported fold takes priority over the layout preference. A vertical fold separates the two panes. A horizontal fold places controls below the result. Keep using the same draft as the window changes.

## Protect saved work

Bookmark a result in its toolbar. The history limit is per notebook and exempts bookmarks. You can choose **Keep all history** in Settings. Clear actions ask for confirmation. Store an archive outside the app before deleting the app or clearing storage. A temporary notebook after a storage error lasts only until you close Math Zen.
