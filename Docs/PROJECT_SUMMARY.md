# How Math CLI fits together

[The app](../MathCLI/App/MathCLIApp.swift) owns a SwiftData container, the active notebook, the calculation model and the StoreKit listener. Failure to open the on-disk store offers retry or an explicitly temporary notebook.

| Area | Main source | Responsibility |
| --- | --- | --- |
| Parser | [OperationExecutor](../MathCLI/Core/Engine/OperationExecutor.swift) | Typed commands, expressions, variables, functions, pipelines, pure previews and scripts |
| Catalog | [OperationRegistry](../MathCLI/Core/Engine/OperationRegistry.swift) | Dispatch, examples, search and operation metadata |
| Work area | [Calculator](../MathCLI/Features/Calculator/CalculatorView.swift) | Prompt, history tape, readout and keyboard |
| Layout | [WorkspaceGeometry](../MathCLI/Features/Calculator/WorkspaceGeometry.swift) | Window sizes, book and tabletop divisions and layout preferences |
| Graphs | [PlotSnapshot](../MathCLI/Core/Operations/Plotting/PlottingOperations.swift) | Immutable samples, inspection and CSV output |
| Tables | [TableLibrary](../MathCLI/Core/Engine/TableLibrary.swift) | Per-notebook in-memory datasets, CSV, JSON and analysis |
| Local storage | [Sessions](../MathCLI/Features/History/Session.swift) and [history](../MathCLI/Models/HistoryEntry.swift) | SwiftData notebooks, drafts, bookmarks and results |
| Memory | [Variables](../MathCLI/Variables/VariableStore.swift) and [functions](../MathCLI/Functions/FunctionRegistry.swift) | Typed values per notebook, a separate last-answer record and migration from older defaults |
| File transfer | [NotebookTransfer](../MathCLI/Features/History/NotebookTransfer.swift) and [TerminalDocument](../MathCLI/Core/Engine/TerminalExchange.swift) | Native backup and Python session interchange |
| Purchases | [ProStore](../MathCLI/Features/Settings/ProStore.swift) | Verified StoreKit access and feature policy |

Start with [the app guide](IOS_APP_GUIDE.md), then read [the compatibility boundaries](PARITY.md) and [the verification workflow](DEVELOPMENT_WORKFLOW.md).
