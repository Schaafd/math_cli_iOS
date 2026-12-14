# Terminal compatibility

The reference is [Schaafd/math_cli at 3c016f0](https://github.com/Schaafd/math_cli/tree/3c016f08d32edd60b064e7e5c36b5d957bc0311b). The iPhone app implements the calculation language natively. The catalog is shared as generated metadata. There is no Python process on the phone.

## What is tested

| Check | What a passing run establishes |
| --- | --- |
| Catalog | The names of all 307 registered operations match the reference. Each documented example runs with its dependencies prepared in isolation. |
| Search | 889 queries compare the entire ranked result list with the terminal. Examples include partial names, categories and words in reverse order. Library also recognizes common symbols and terms such as `√` and `average` as search shortcuts. |
| Portable examples | 199 checked-in results are evaluated through the same parser as the app. |
| Workflows | 23 ordered scenarios exercise 88 steps, including state, commands, pipes and expressions. |
| Differential comparisons | 3,702 generated inputs across 259 commands. This includes 759 inputs rejected by both implementations. A shared rejection checks the outcome, not the wording of an error. |
| Expressions | 154 steps cover operator precedence, roots, factorials, lists, tuples, nested calls, complex values and extra arguments to `gcd` and `lcm`. Both calculators reject 27 of these inputs. |
| Rounding | 97 exact comparisons include decimals near ties, rounding to tens or hundreds, large values and the smallest representable fractions. |
| Statistics | 396 cases with 57 shared rejections cover small differences around a large baseline, opposing pairs, constant series, underflow and large changes of scale. |
| Table operations | 56 checks across 23 commands compare native results with pandas, including numeric grouping, missing combinations, filtering, correlations, pivot tables and CSV export. The CSV comparison checks exact values without requiring a specific numeric type. Samples must be distinct rows drawn from the source. |
| Algebra and matrices | 50 comparisons exercise symbolic expressions, derivatives, integrals, limits, Taylor series, real eigenvalues and eigenvectors. Equivalent eigenvectors can differ in sign or order. |
| Graphs | Nine charts render in the CLI. Native plot kinds, samples and applicable fits are checked against their data. Each platform draws its own chart. |
| Notebook operations | 31 connected steps check variables, functions, files, local script scope, error recovery and verbose output. |
| Sync and sharing | A terminal session crosses a coordinated folder to Swift, continues there, and returns with a new bookmark, name and answer. Each simulator also sends a native Drive replica to Python. 36 examples in four formats give 144 comparisons, including signed and nested exponents. |
| Local MCP | The installed stdio server picks up a Terminal notebook and runs a function. Swift renames the notebook, bookmarks a row and updates the answer. The client refreshes twice, checks for duplicates, exports the bookmark and returns the notebook to Terminal. A scratch client must reject access. The test uses a temporary home and folder. |
| File exchange | A Python session is exported, read and extended by the native engine, then imported by the Python CLI. Ten history entries, typed prime factors, a variable, a function, the previous answer, a NumPy matrix, an indexed pandas table and a Series are checked. |
| Simulator return | Each simulator opens a [session from the CLI](../MathCLITests/Fixtures/Bridge.json) in the app model, continues from 24 to 25 and exports it. Python reopens each file and checks that the next answer is 26. It also checks ten history entries, two functions, prime factors and a matrix. The default Files export is checked for the exact set of local values. A separate command export verifies inclusion of shared values. |
| iOS persistence | Separate tests exercise SwiftData migration, legacy defaults, native and terminal notebook restoration, bookmarks, drafts, history retention and opening malformed input. |

The combined behavioral suites cover all 307 registered names. The comparison fails if any name is missing. The counts overlap. Running an example establishes that its command works for that input. It does not establish numerical equivalence for every possible argument or every optional Python dependency. The differential suite compares integers exactly, other numbers using a relative tolerance of `1e-8` and results expected to be zero using an absolute tolerance of `1e-12`. The checked-in reference tests have their own tolerances.

## Round trip

Download [Bridge.json](../MathCLITests/Fixtures/Bridge.json) or run the following in a named terminal session.

~~~text
radius = 12
def double x = multiply $x 2
double $radius
export_session bridge.json
~~~

Transfer the JSON using Files. Tap the notebook name → **Import notebook** on the phone. Enter `ans + 1` and expect **25**. Export **Terminal session · JSON**, copy the result to the terminal and run `import_session bridge.json`. Enter `ans + 1` for **26**. Check `double $radius` for **24**.

| Format or action | Behavior |
| --- | --- |
| Terminal session · JSON | Local variables, functions, `ans` and history. The phone adds optional bookmark and chart metadata. Other clients may discard extra fields. |
| Terminal with shared values · JSON | Adds shared variables and legacy shared functions. Locals win on a name collision. Appears only when there is something shared. |
| `export_session file.json` | Includes currently visible shared values, like `export_vars`. Check the contents before sharing. `markdown` and `latex` are also available as the final format argument. |
| Import notebook | Always creates a new notebook, with a unique name and identifiers. It checks data before inserting and never replays history. |
| `import_session file.json` | With history, opens a separate notebook in the app. With no history, merges variables and functions into the current notebook. Passing `false` for a workspace-only file replaces local definitions and values. |
| Notebook archive · JSON | Phone-specific backup of one or more notebooks. Preserves the selected notebook, open and closed state, drafts, editable graphs, the calculator memory register, clear-display position, bookmarks, typed values, definitions and saved graph samples. |
| Tables and scripts | Save open tables separately with `save_data`. Transfer script files explicitly. Opening a notebook does not execute a script. |

An imported session keeps the file’s execution order. A script can emit several results at the same time, and wall clocks can move backwards. The app preserves the original timestamps for display and records the execution order separately. The same order drives the calculator tape, history, archives and return to the terminal.

A notebook archive covers notebook contents. Global preferences, personal recipe collections, shared bindings, live table handles and StoreKit rights are separate. Export shared values explicitly when needed. File imports create independent copies. [Opt-in folder sync](IOS_APP_GUIDE.md#sync-over-icloud-drive) uses stable IDs, per-field logical clocks and separate files for each writer. It checks the folder while the app is active. The provider handles network delivery. Tests exercise disposable folders and do not establish delivery through a particular Apple account.

## Device-specific tools

- **Format & share → LaTeX** and the Mac companion use the same math layout and vector page drawing. On a Mac with the updated companion installed, use `math share ivory`, `math share midnight` or `math share clear` to request those pages from the CLI. The cross-platform `math format latex` and `math share latex` commands remain text transforms and match **Text → TeX**.
- Degree keys write explicit conversion expressions such as `sin(to_radians(30))`. Bare trig stays in radians across devices. The calculator memory register and live graph draft travel in a native backup only. Save a curve to history to keep a snapshot. Editable curves, window settings and local memory never alter the portable session format.
- The command catalog and two calculator destinations are indexed locally for Spotlight. Siri and Services evaluate a short, isolated expression with no active notebook. Full command execution through MCP runs in the [terminal installation](https://github.com/Schaafd/math_cli/blob/3c016f08d32edd60b064e7e5c36b5d957bc0311b/docs/local-mcp.md) with explicit access.
- On iPhone and iPad, Sign in with Apple gates folder access in the sync interface. On macOS, the terminal checks the system iCloud identity before exchanging iCloud Drive files. These are separate from the App Store account that restores trial and lifetime purchases. No login is required for local work, manual file import or export.

## Expected differences

- Numeric expressions use finite Swift `Double` values. Integer algorithms have machine limits. Python’s arbitrary precision, exact fractions and full symbolic algebra are outside this engine. Rounding the display leaves the underlying answer unchanged.
- Literal complex coefficients use `j`, as in `2+3j`. Phone readouts show `i` and copied results use terminal syntax with the original components. The arithmetic operators, magnitudes, sums and products accept complex values. Commands that require a real input still reject them. Numeric lists and tuples share the same native representation. Nested real rows must form a rectangle.
- Native algebra supports bounded polynomial operations, symbolic derivatives and antiderivatives for supported polynomials, selected series, numerical integration and finite limits. Unsupported symbolic forms may produce a useful error where a full SymPy installation can continue.
- Real matrices are bounded to 256 rows and 256 columns. Complex eigenpairs are unsupported. Eigenvectors can differ in sign or order. Matrices export as numeric arrays with a NumPy float64 tag. Simple sequences can lose tuple, set or dtype distinctions.
- The table engine accepts UTF-8 CSV and JSON records, up to 8 MiB, 64 columns, 10,000 rows and 100,000 cells. It preserves original indexed pandas payloads on an unchanged round trip. Edited tables use inferred numeric columns and a new index. Numeric group and pivot keys sort by value. `bin_data` uses one-based bin numbers in the native preview, where pandas uses interval labels. Null handling, mixed-type sorting, sampling, date inference, object columns and other pandas-specific behavior may differ.
- Graphs use saved Swift Charts samples. Formula plots start with 241 positions, omit non-finite samples and break detected discontinuities. A plot is a sample of the function and can miss narrow features. Histogram intervals include the lower bound and exclude the upper bound except for the final bin.
- Commands and UTF-8 scripts are bounded to 64 KiB. The evaluator limits nested calls, pipeline length and work. A script gets a local scope for ordinary assignments. An explicit `persist`, a function definition or a file write can outlive the script. Typed file paths use the app’s Files folder. Importers can also open documents chosen in the system picker. Notebook JSON is bounded to 32 MiB.
- The command catalog describes built-in math operations. Terminal host commands, external Python plugins, shell behavior, console rendering and direct paths to a Mac are platform-specific. The app provides native controls for search, settings, history, plotting, files and notebook management.

See [development and tests](DEVELOPMENT_WORKFLOW.md) to reproduce the comparison or update the pinned revision.
