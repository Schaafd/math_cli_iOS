"""Round-trip a real Math CLI notebook through the iPhone Swift sources.

Run with the trusted terminal checkout's Python virtualenv on macOS.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path
from shutil import copyfile
from tempfile import TemporaryDirectory

from mcp_exchange import compare_mcp
from numeric_parity import (
    CATALOG,
    compare,
    compare_expressions,
    compare_rounding,
    compare_statistics,
)
from table_parity import compare_tables
from workflow_parity import compare_graphs, compare_math, compare_notebook

ROOT = Path(__file__).resolve().parents[1]


def compare_search(metadata, probe: Path, environment: dict[str, str]) -> None:
    """Check the entire ranked list, including categories and partial names."""
    from cli.command_parser import CATEGORY_NAMES, search_operations

    queries = {"", "a", "sqrt", "square root", "mul", "area circle", "circle area",
               "celsius fahrenheit", "rad", "deviat", "inverse sine", "std_",
               "import_", "graph", "gcd", "  STEP  ", "mean", "unknown term"}
    queries.update(CATEGORY_NAMES.values())
    for name in metadata:
        if name.startswith("_"):
            continue
        queries.update((name, name[:3], name[-3:], name.replace("_", " "), " ".join(reversed(name.split("_")))))
    ordered = sorted(queries)
    response = subprocess.run([probe, "--search"], check=True, env=environment,
                              input=json.dumps(ordered), capture_output=True, text=True)
    matches = json.loads(response.stdout)
    for query, actual in zip(ordered, matches, strict=True):
        expected = search_operations(metadata, query)
        if expected != actual:
            raise AssertionError(f"Search {query!r} expected {expected[:8]}, got {actual[:8]}")
    print(f"Compared {len(queries)} complete command search rankings")


def check(folder: Path) -> None:
    import numpy as np
    import pandas as pd
    from cli.command_engine import MathCommandEngine
    from core.plugin_manager import PluginManager
    from core.variables import get_variable_store
    from utils.sessions import SessionManager

    manager = PluginManager()
    manager.discover_plugins()
    sessions = SessionManager(config_dir=folder / "notebooks")
    sessions.create_session("Bridge")
    terminal = MathCommandEngine(manager, manager.get_operations_metadata(), session_manager=sessions)
    frame = pd.DataFrame({"tag": ["001", "002"], "active": [True, False], "n": [2, 5]}, index=["A", "B"])
    get_variable_store().set("cities", frame)
    get_variable_store().set("units", frame["n"])
    for command in [
        "radius = 12",
        "add 7 2 | multiply 2",
        "def double x = multiply $x 2",
        "double 9",
        "prime_factors 84",
        "sqrt 81",
        'export_session "cli.json"',
    ]:
        terminal.execute(command)

    paths = ["Core/Engine", "Core/Operations", "Variables", "Functions"]
    sources = sorted(file for part in paths for file in (ROOT / "MathCLI" / part).rglob("*.swift"))
    probe = folder / "probe"
    subprocess.run(
        [
            "swiftc", "-O", "-swift-version", "5", "-default-isolation", "MainActor",
            "-parse-as-library", "-DMATHCLI_PROBE", "-Xcc", "-DACCELERATE_NEW_LAPACK",
            *sources, ROOT / "Tools/TerminalProbe.swift", "-o", probe,
        ],
        check=True,
    )
    copyfile(CATALOG, folder / "Commands.json")
    environment = {**os.environ, "CFFIXED_USER_HOME": str(folder)}
    compare_search(manager.get_operations_metadata(), probe, environment)
    subprocess.run([probe, folder], check=True, env=environment)
    subprocess.run([probe, "--timing"], check=True, env=environment)

    sessions.create_session("Separate")
    terminal.restore_answer()
    assert not get_variable_store().has("radius")
    terminal.execute('import_session "phone.json"')
    history = sessions.get_current_commands()
    # The terminal preserves the existing notebook and gives the import a suffix.
    assert sessions.current_session["name"] == "Bridge (2)"
    assert len(history) == 10
    assert history[4]["result"] == {2: 2, 3: 1, 7: 1}
    assert history[-2]["result"] == {3: 2, 5: 1}
    pd.testing.assert_frame_equal(get_variable_store().get("cities"), frame)
    pd.testing.assert_series_equal(get_variable_store().get("units"), frame["n"])
    assert history[0]["command"] == "radius = 12"
    assert history[-1]["result"] == 24
    assert terminal.execute("ans + 1").result == 25
    assert terminal.execute("double $radius").result == 24
    matrix = get_variable_store().get("m")
    assert isinstance(matrix, np.ndarray) and matrix.shape == (2, 2)
    np.testing.assert_array_equal(matrix, [[1, 2], [3, 4]])
    print("Passed CLI → iPhone engine → CLI with history, ans, variable, function, factors, matrix, indexed table and series")
    from utils import drive
    from utils.equations import format_equation
    from utils.history import HistoryManager

    expressions = ["pi * 12^2", "sqrt(16) + 3**-2", "x^1.2", "pi2 + sin(tau)", "sqrt((x+1)^2)",
                   "speed_m / seconds", "prime_factors 36", 'save_data data "a/b"', "x != 3", "a^2 + b^2 = c^2",
                   "x ^ 2", "x ** -3", "a^-(1+2)", "2^3^2", "x^(a+b)^3", "a^pi", "x^sqrt(9)",
                   'sin(x)^cos(x)', '"x ^ 2"', "√ + #_{}", "42\x1b", "2 ^ -3 + 1", "x ^", "(x^2)^3",
                   "a^" * 45 + "2", "script", "run_script\tfile/path", r'"a\\b & ~%$"',
                   "x^−2", "x ** − 2", "x⁻¹²", "a² + b² = c²", '"a²" + x⁴', "4^+ 6",
                   "π * r²", "x⁺³y⁻²"]
    formatted = subprocess.run([probe, "--format"], check=True, env=environment, input=json.dumps(expressions),
                               capture_output=True, text=True)
    assert json.loads(formatted.stdout) == [[format_equation(x, style) for style in
                                           ["pretty", "plain", "latex", "markdown"]] for x in expressions]
    drive_folder = folder / "Test Drive"
    drive_folder.mkdir()
    mac = SessionManager(folder / "sync-terminal")
    mac.create_session("Garden")
    recent = HistoryManager(history_file=mac.config_dir / "history.json")
    interactive = MathCommandEngine(manager, manager.get_operations_metadata(), session_manager=mac, history=recent)
    for command in ["width = 12", "def double x = multiply $x 2", "double $width"]:
        interactive.execute(command)
    drive.action(mac, recent, ["on", str(drive_folder)])
    subprocess.run([probe, "--sync", drive_folder], check=True, env=environment)
    drive.action(mac, recent, ["now"])
    interactive.restore_answer()
    assert mac.current_session["name"] == "Garden plans"
    assert len(recent.history) == len(mac.get_current_commands()) == 4
    assert recent.get_bookmark("Width")["result"] == 12
    assert interactive.execute("ans + 1").result == 26
    assert interactive.execute("double $width").result == 24
    drive.action(mac, recent, ["off"])
    print(f"Passed folder sync from Python to Swift and back, with history, bookmarks, rename, ans and {4 * len(expressions)} format checks")
    compare_mcp(folder, probe)
    numbers = MathCommandEngine(manager, manager.get_operations_metadata(), record_history=False)
    covered = {"export_session", "import_session"}
    for suite in (
        compare, compare_expressions, compare_rounding, compare_statistics,
        compare_tables, compare_math, compare_graphs, compare_notebook,
    ):
        commands = suite(numbers, probe, environment)
        covered.update(command.split()[0] for command in commands)
    catalog = set(json.loads(CATALOG.read_text()))
    missing = sorted(catalog - covered)
    if missing:
        raise AssertionError(f"Commands without a terminal and native behavior check: {missing}")
    print(f"Covered all {len(catalog)} registered commands across the different suites")


if __name__ == "__main__":
    sys.path.insert(0, str(Path(sys.argv[1]).resolve(strict=True)))
    with TemporaryDirectory() as work:
        for key in ("HOME", "USERPROFILE", "APPDATA", "XDG_CONFIG_HOME"):
            os.environ[key] = work
        os.chdir(work)
        check(Path(work))
