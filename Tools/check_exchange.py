"""Round-trip a real Math CLI notebook through the iPhone Swift sources.

Run with the trusted terminal checkout's Python virtualenv on macOS.
"""
from __future__ import annotations

import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]


def check(folder: Path) -> None:
    from cli.command_engine import MathCommandEngine
    from core.plugin_manager import PluginManager
    from core.variables import get_variable_store
    from utils.sessions import SessionManager
    import numpy as np

    manager = PluginManager()
    manager.discover_plugins()
    sessions = SessionManager(config_dir=folder / "notebooks")
    sessions.create_session("Bridge")
    terminal = MathCommandEngine(manager, manager.get_operations_metadata(), session_manager=sessions)
    for command in [
        "radius = 12",
        "add 7 2 | multiply 2",
        "def double x = multiply $x 2",
        "double 9",
        "sqrt 81",
        'export_session "cli.json"',
    ]:
        terminal.execute(command)

    paths = ["Core/Engine", "Core/Operations", "Variables", "Functions"]
    sources = sorted(file for part in paths for file in (ROOT / "MathCLI" / part).rglob("*.swift"))
    probe = folder / "probe"
    subprocess.run(
        [
            "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-parse-as-library", "-Xcc", "-DACCELERATE_NEW_LAPACK",
            *sources, ROOT / "Tools/TerminalProbe.swift", "-o", probe,
        ],
        check=True,
    )
    subprocess.run([probe, folder], check=True, env={**os.environ, "CFFIXED_USER_HOME": str(folder)})

    sessions.create_session("Separate")
    terminal.restore_answer()
    assert not get_variable_store().has("radius")
    terminal.execute('import_session "phone.json"')
    history = sessions.get_current_commands()
    # The terminal preserves the existing notebook and gives the import a suffix.
    assert sessions.current_session["name"] == "Bridge (2)"
    assert len(history) == 8
    assert history[0]["command"] == "radius = 12"
    assert history[-1]["result"] == 24
    assert terminal.execute("ans + 1").result == 25
    assert terminal.execute("double $radius").result == 24
    matrix = get_variable_store().get("m")
    assert isinstance(matrix, np.ndarray) and matrix.shape == (2, 2)
    np.testing.assert_array_equal(matrix, [[1, 2], [3, 4]])
    print("Passed CLI → iPhone engine → CLI with history, ans, variable, function and matrix")


if __name__ == "__main__":
    sys.path.insert(0, str(Path(sys.argv[1]).resolve(strict=True)))
    with TemporaryDirectory() as work:
        for key in ("HOME", "USERPROFILE", "APPDATA", "XDG_CONFIG_HOME"):
            os.environ[key] = work
        os.chdir(work)
        check(Path(work))
