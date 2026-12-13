"""Reopen actual calculator exports from trusted XCTest layout artifacts.

Usage: python Tools/check_return.py /path/to/math_cli /path/to/layouts
The terminal uses a fresh temporary home. No saved command is replayed.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory


def returned_files(directory: Path, prefix: str) -> dict[str, Path]:
    files: dict[str, Path] = {}
    for manifest in directory.rglob("manifest.json"):
        for case in json.loads(manifest.read_text()):
            for item in case["attachments"]:
                if not item["suggestedHumanReadableName"].startswith(prefix):
                    continue
                device = item["deviceName"]
                path = manifest.parent / Path(item["exportedFileName"]).name
                if device in files or not path.is_file() or path.stat().st_size > 1_000_000:
                    raise ValueError(f"Unexpected notebook attachment for {device}")
                files[device] = path
    return files


def check(files: dict[str, Path], replicas: dict[str, Path]) -> None:
    from utils import drive, notebook_sync
    from utils.history import HistoryManager
    from cli.command_engine import MathCommandEngine
    from core.plugin_manager import PluginManager
    from core.variables import get_variable_store
    from utils.sessions import SessionManager
    import numpy as np

    manager = PluginManager()
    manager.discover_plugins()
    for number, (device, path) in enumerate(sorted(replicas.items())):
        folder = Path.cwd() / f"drive-{number}"
        folder.mkdir()
        packet = json.loads(path.read_bytes())
        notebook_sync.validate(packet, packet["book"])
        filename = f"mathcli-{packet['book']}-{packet['writer']}.json"
        (folder / filename).write_bytes(path.read_bytes())
        local = SessionManager(config_dir=Path.cwd() / f"local-{number}")
        recent = HistoryManager(history_file=local.config_dir / "history.json")
        drive.action(local, recent, ["on", str(folder)])
        local.load_session("Orchard")
        engine = MathCommandEngine(manager, manager.get_operations_metadata(), session_manager=local, history=recent)
        engine.restore_answer()
        assert len(local.get_current_commands()) == len(recent.history) == 3
        assert recent.get_bookmark("Span")["result"] == 24
        assert not get_variable_store().has("onlyOnPhone")
        assert engine.execute("ans + 1").result == 25
        assert engine.execute("twice $width").result == 24
        drive.action(local, recent, ["now"])
        drive.action(local, recent, ["now"])
        assert len(local.get_current_commands()) == len(recent.history) == 5
        print(f"{device} → Drive → CLI passed with bookmark, function, ans and idempotent sync")

    sessions = SessionManager(config_dir=Path.cwd() / "sessions")
    engine = MathCommandEngine(manager, manager.get_operations_metadata(), session_manager=sessions)
    for device, path in sorted(files.items()):
        sessions.create_session("Empty")
        engine.restore_answer()
        assert not get_variable_store().has("radius")
        source = path.read_bytes()
        data = json.loads(source)
        assert data["name"] == "Bridge" and data["history"][-1]["bookmarked"] is True
        assert set(data["variables"]) == {"ans", "radius", "m"}, "Unexpected shared value in a notebook export"
        assert set(data["functions"]) == {"double", "increment"}
        Path("returned.json").write_bytes(source)
        engine.execute("import_session returned.json")
        history = sessions.get_current_commands()
        assert len(history) == 10
        assert history[0]["command"] == "radius = 12"
        assert history[3]["result"] == 25 and history[5]["result"] == 13
        assert history[7]["result"] == {3: 2, 5: 1}
        assert history[-1]["result"] == 25
        assert engine.execute("ans + 1").result == 26
        assert engine.execute("double $radius").result == 24
        assert engine.execute("increment $radius").result == 13
        matrix = get_variable_store().get("m")
        assert isinstance(matrix, np.ndarray)
        np.testing.assert_array_equal(matrix, [[1, 2], [3, 4]])
        print(f"{device} → CLI passed with 10 entries, 2 functions, matrix, factors and ans + 1 = 26")


if __name__ == "__main__":
    sys.path.insert(0, str(Path(sys.argv[1]).resolve(strict=True)))
    directory = Path(sys.argv[2]).resolve(strict=True)
    files = returned_files(directory, "ReturnToTerminal")
    replicas = returned_files(directory, "DriveToTerminal")
    expected = {"iPhone 17e", "iPhone Duo", "iPad Pro 11-inch (M5)"}
    if replicas.keys() != expected:
        raise SystemExit(f"Expected Drive files from {sorted(expected)}, found {sorted(replicas)}")
    if files.keys() != expected:
        raise SystemExit(f"Expected {sorted(expected)}, found {sorted(files)}")
    with TemporaryDirectory() as work:
        for key in ("HOME", "USERPROFILE", "APPDATA", "XDG_CONFIG_HOME"):
            os.environ[key] = work
        os.chdir(work)
        check(files, replicas)
